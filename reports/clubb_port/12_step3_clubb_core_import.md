# Step 3 CLUBB Core Import Results

## Status

Step 3 is complete.

WRF now has a WRF-local, compile-only CLUBB source area at `phys/clubb/`. The copied CAM CLUBB core compiles into `WRF_Core`, WRF links successfully, and the existing MYNN squall cloud/PBL smoke case still runs unchanged.

This step did not add `bl_pbl_physics=25`, Registry fields, a WRF CLUBB adapter, namelist options, or any runtime calls into CLUBB.

## Imported Source

Source base:

- CAM reference: `/home/guntherhuebler/Code/cam/src/physics/clubb/src/CLUBB_core`
- WRF destination: `phys/clubb/CLUBB_core`

Imported content:

- 67 `CLUBB_core/*.F90` files from CAM.
- `phys/clubb/CLUBB_core/CMakeLists.txt` retained only for provenance.
- `phys/clubb/CMakeLists.txt` added as the WRF build wrapper.
- `phys/clubb/README.md` added to document provenance and exclusions.
- `phys/clubb/input/parameter_and_flag_configs/default/tunable_parameters.in` copied from old WRF-CLUBB.
- `phys/clubb/input/parameter_and_flag_configs/default/configurable_model_flags.in` copied from old WRF-CLUBB.

Explicitly not imported:

- SILHS sources.
- `silhs_parameters.in`.
- CLUBBSTATS host wiring.
- CAM `clubb_mf`.
- CAM host-model wrappers.
- Old WRF-CLUBB adapter code.

## Build Integration

Touched WRF files:

- `phys/CMakeLists.txt`: adds `add_subdirectory(clubb)`.
- `phys/clubb/CMakeLists.txt`: lists CLUBB core sources, adds CLUBB include path, finds LAPACK, links LAPACK into `WRF_Core`, and defines `CLUBB_REAL_TYPE=${RWORDSIZE}`.

Important compile details:

- CLUBB sources compile directly into `${PROJECT_NAME}_Core`.
- `stats_netcdf.F90` is included because CAM CLUBB core modules import it even though v1 is not enabling stats output.
- NetCDF Fortran is already part of this WRF build path.
- LAPACK was found by CMake and linked through Intel MKL on this machine.
- `CLUBB_REAL_TYPE` follows WRF's existing `RWORDSIZE` precision control: normal single-precision builds use `4`, and `USE_DOUBLE=ON` builds should pass `8`.
- `CLUBB_REAL_TYPE=${RWORDSIZE}` is currently a target-wide compile definition. That is acceptable for this compile gate because the macro is only used by CLUBB code, but a dedicated CLUBB library target would be cleaner later.

Observed generated build evidence:

- In the verified single-precision build, `Fortran_DEFINES` contains `-DCLUBB_REAL_TYPE=4`.
- `Fortran_INCLUDES` contains `phys/clubb/CLUBB_core`.
- Final `wrf` link includes `libWRF_Core.a`, MKL LAPACK libraries, and NetCDF Fortran/C libraries.
- Installed module files include `clubb_precision.mod`, `advance_clubb_core_module.mod`, and `clubb_api_module.mod`.

## Verification Run

Command run:

```bash
RUN_MINUTES=20 MIN_HISTORY_TIMES=10 JOBS=4 ./run_mynn_squall2d_cloud_script.sh
```

Result:

- Configure completed.
- `WRF_Core`, `wrf`, and `ideal` built successfully.
- MYNN squall cloud/PBL case completed and passed script validation.

Output file:

```text
/home/guntherhuebler/Code/WRF/install_squall2d_cloud_gnu13_cpp/test/em_squall2d_x_mynn_cloud/wrfout_d01_0001-01-01_00:00:00
```

Validation summary:

- 21 history records from `0001-01-01_00:00:00` to `0001-01-01_00:20:00`.
- `BL_PBL_PHYSICS=5`.
- `QCLOUD` max `0.00384621 kg/kg`; first nonzero at `00:03:00`.
- `QRAIN` max `0.00670652 kg/kg`; first nonzero at `00:06:00`.
- `RAINNC` max `0.0733785 mm`; first nonzero at `00:13:00`.
- `QKE` max `18.8047`; first nonzero at `00:01:00`.
- `PBLH` max `339.632 m`; first nonzero above 1 m at `00:01:00`.
- Surface inputs are active: nonzero `HFX`, `QFX`, and `UST`.

## Issues Found And Fixed

The first build failed in `clubb_precision.F90` because CAM normally supplies `CLUBB_REAL_TYPE` through its build system. Old WRF-CLUBB used `-DCLUBB_REAL_TYPE=4` for its single-precision builds. The WRF wrapper now derives `CLUBB_REAL_TYPE` from WRF's existing `RWORDSIZE` setting.

A first attempt to attach this as a per-source CMake definition did not reach the generated WRF Fortran compile rules. The working implementation uses `target_compile_definitions(${PROJECT_NAME}_Core PRIVATE CLUBB_REAL_TYPE=${RWORDSIZE})`.

## Remaining Risks

- The build currently compiles CLUBB unconditionally. Before upstream-quality cleanup, decide whether to add a proper `ENABLE_CLUBB` build option or keep CLUBB always available in this branch.
- `CLUBB_REAL_TYPE` now follows `RWORDSIZE`, but double precision behavior is not tested yet.
- LAPACK is now a required dependency for this build path. It resolved to MKL here, but portability to other compiler/module environments needs a separate check.
- `stats_netcdf.F90` is compiled for module dependency reasons. This does not mean CLUBBSTATS is in v1, but future adapter work should avoid accidentally exposing stats-heavy runtime behavior.
- Parameter files came from old WRF-CLUBB because no standalone CAM parameter files were found in the CAM physics source tree inspected here. Their values should be reviewed before first real CLUBB physics runs.
- No runtime CLUBB call has happened yet. This step proves compile/link only.
- MPI, OpenMP, restart, and double precision have not been tested.

## Next Implementation Gate

Proceed to Step 4: add WRF Registry and scheme plumbing for `bl_pbl_physics=25`.

Recommended Step 4 sequence:

1. Add `CLUBBSCHEME` as a Registry package selected by `bl_pbl_physics=25`.
2. Add the minimal CLUBB state fields from the Step 2 MYNN wiring checklist.
3. Add a temporary no-op `module_bl_clubb` adapter branch through `module_physics_init.F`, `module_pbl_driver.F`, RK driver argument plumbing, and `module_physics_addtendc.F`.
4. Compile and run the same MYNN smoke case to verify no behavior changed.
5. Run a short `PBL_SCHEME=25 LABEL=clubb` case only after the no-op branch can fail or report clearly rather than silently doing the wrong thing.
