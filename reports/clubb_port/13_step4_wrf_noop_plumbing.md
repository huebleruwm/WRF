# Step 4 WRF No-Op CLUBB Plumbing Results

## Status

Step 4 is complete.

WRF now recognizes `bl_pbl_physics=25` as `CLUBBSCHEME`, allocates the minimal
CLUBB state set, enters CLUBB initialization and PBL-driver branches, passes
CLUBB Registry fields from the RK driver into `pbl_driver`, and applies the
standard PBL tendency add path for theta, momentum, vapor, and cloud liquid.

This step intentionally does not call `advance_clubb_core_api`. The new adapter
is a no-op checkpoint: it zeros CLUBB-owned state and PBL tendencies so the WRF
integration surface can be compiled and run before real CLUBB physics is added.

## Touch Points

Registry and generated constants:

- `Registry/Registry.EM_COMMON`
  - Added minimal CLUBB state fields:
    `wpthlp_sgs`, `wprtp_sgs`, `wp2_sgs`, `wp3_sgs`, `rtp2_sgs`,
    `thlp2_sgs`, `rtpthlp_sgs`, `upwp_sgs`, `vpwp_sgs`, `up2_sgs`,
    `vp2_sgs`, `rcm_CLUBB`, `cf_CLUBB`.
  - Added `package clubbscheme bl_pbl_physics==25`.

Build integration:

- `phys/clubb/CMakeLists.txt`
  - Added the WRF wrapper source `phys/clubb/WRF/module_bl_clubb.F90`.
- `tools/CMakeLists.txt`
  - Added Registry input files to the `registry_code` dependency list so edits
    to `Registry.EM`, `registry.em_shared_collection`, or
    `Registry.EM_COMMON` regenerate `module_state_description.F` and generated
    allocation files.

WRF runtime plumbing:

- `phys/clubb/WRF/module_bl_clubb.F90`
  - Added `CLUBB_bl_init`.
  - Added no-op `CLUBB_bl_scheme`, which zeros CLUBB state, selected PBL
    tendencies, and `PBLH`.
- `phys/module_physics_init.F`
  - Added `CASE (CLUBBSCHEME)` with MYNN-like surface-layer compatibility
    checks and a call to `CLUBB_bl_init`.
- `phys/module_pbl_driver.F`
  - Added `CLUBBSCHEME` import.
  - Added optional CLUBB state arguments.
  - Added `CASE (CLUBBSCHEME)` with explicit `PRESENT` checks and a call to
    `CLUBB_bl_scheme`.
- `dyn_em/module_first_rk_step_part1.F`
  - Passed `grid%...` CLUBB state arrays into `pbl_driver`.
- `phys/module_physics_addtendc.F`
  - Added `CASE (CLUBBSCHEME)` to apply PBL tendencies through WRF's normal
    tendency adders.

Test harness:

- `run_mynn_squall2d_cloud_script.sh`
  - Added `EXPECT_CLUBB_NOOP=1` validation mode.
  - Made output-variable lookup case-tolerant because WRF writes the CLUBB
    history names as uppercase NetCDF variables.

## Verification

MYNN regression command:

```bash
RUN_MINUTES=20 MIN_HISTORY_TIMES=10 JOBS=4 ./run_mynn_squall2d_cloud_script.sh
```

MYNN result:

- Build completed.
- `ideal` and `wrf` completed.
- `wrf.log` ended with `SUCCESS COMPLETE WRF`.
- Output:
  `/home/guntherhuebler/Code/WRF/install_squall2d_cloud_gnu13_cpp/test/em_squall2d_x_mynn_cloud/wrfout_d01_0001-01-01_00:00:00`
- 21 history records from `00:00:00` through `00:20:00`.
- `BL_PBL_PHYSICS=5`.
- `QCLOUD` max `0.00384621 kg/kg`.
- `QRAIN` max `0.00670652 kg/kg`.
- `RAINNC` max `0.0733785 mm`.
- `PBLH` max `339.632 m`.
- `QKE` max `18.8047`.

CLUBB no-op command:

```bash
RUN_MINUTES=20 MIN_HISTORY_TIMES=10 JOBS=4 EXPECT_CLUBB_NOOP=1 PBL_SCHEME=25 LABEL=clubb_noop ./run_mynn_squall2d_cloud_script.sh
```

CLUBB no-op result:

- Build completed.
- `ideal` and `wrf` completed.
- `wrf.log` ended with `SUCCESS COMPLETE WRF`.
- Output:
  `/home/guntherhuebler/Code/WRF/install_squall2d_cloud_gnu13_cpp/test/em_squall2d_x_clubb_noop_cloud/wrfout_d01_0001-01-01_00:00:00`
- 21 history records from `00:00:00` through `00:20:00`.
- `BL_PBL_PHYSICS=25`.
- `QCLOUD` max `0.00397582 kg/kg`.
- `QRAIN` max `0.00674639 kg/kg`.
- `RAINNC` max `0.0379456 mm`.
- `HFX`, `QFX`, and `UST` are nonzero, so surface inputs are available.
- `PBLH` remains `0`, as expected for the no-op adapter.
- All 13 CLUBB fields are present in history output and exactly zero.

## Issues Found And Fixed

The first wrapper compile failed because `wrf_debug` is an external WRF routine,
not a public procedure exported by `module_wrf_error`. The no-op wrapper now has
no WRF logging dependency; debug output remains in `module_pbl_driver.F`.

The first full build after the Registry edit reused stale generated Registry
files. WRF's CMake `registry_code` rule depended on the Registry executable but
not on the Registry source files. `tools/CMakeLists.txt` now adds the active
Registry wrapper and shared Registry files to the dependency list.

The first no-op validation failed because WRF writes the new CLUBB fields as
uppercase NetCDF history variables, for example `WPTHLP_SGS`. The test harness
now resolves output variables case-insensitively.

## Current Limitations

- The CLUBB branch is intentionally no-op. No host-column preparation, parameter
  read, `advance_clubb_core_api` call, CLUBB tendency translation, or restart
  initialization has been implemented.
- `PBLH` is zero in the CLUBB no-op output. That is expected now but must be
  produced by the real adapter.
- The no-op adapter zeros only liquid-focused PBL tendencies. Ice coupling is
  deferred until the real adapter explicitly owns that behavior.
- Only serial single-precision `EM_SQUALL2D_X` was tested in this step. MPI,
  OpenMP, restart, double precision, and real-data cases remain untested.

## Next Implementation Gate

Proceed to the first real CLUBB adapter:

1. Add minimal CLUBB initialization state and parameter-file reading.
2. Build a per-column host-to-CLUBB translation around `advance_clubb_core_api`.
3. Map CLUBB outputs back to WRF tendencies and the 13 Registry state fields.
4. Reuse the same MYNN and `PBL_SCHEME=25` squall smoke tests, then add a
   restart split test once the real adapter has prognostic CLUBB state.
