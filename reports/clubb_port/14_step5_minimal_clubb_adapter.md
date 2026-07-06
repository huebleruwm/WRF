# Step 5 Minimal CLUBB Adapter Results

## Status

Step 5 is complete as a first active-physics gate.

WRF can now select `bl_pbl_physics=25`, enter the CLUBB PBL driver branch, prepare WRF columns, call `advance_clubb_core_api`, translate updated CLUBB mean state back into WRF PBL tendencies, and write nonzero CLUBB SGS/cloud fields to WRF history output.

This is not yet a final WRF-CLUBB implementation. It is the smallest practical adapter that proves the core call can run inside WRF 4.8 without SILHS, CLUBBSTATS, CAM `clubb_mf`, or broad WRF refactoring.

## Implemented Scope

New active adapter behavior:

- `phys/clubb/WRF/module_bl_clubb.F90`
  - Keeps `CLUBB_bl_init()` intentionally light; core setup is lazy because the first PBL call has the actual WRF column heights.
  - Initializes CLUBB once for the current vertical level count.
  - Uses WRF `z_at_w` as CLUBB momentum-level heights and WRF `z` as thermodynamic-level heights.
  - Calls `setup_grid_api`, `setup_grid_heights_api`, `calc_derrived_params_api`, `check_clubb_settings_api`, `check_parameters_api`, `init_pdf_params_api`, and `init_pdf_implicit_coefs_terms_api`.
  - Converts each WRF column into CLUBB arrays for winds, `thlm`, `rtm`, pressure, Exner, density, vertical velocity, surface heat/moisture/momentum fluxes, and the required CLUBB moment state.
  - Calls `advance_clubb_core_api` once per WRF `j` row using an `i`-batched multi-column chunk.
  - Writes updated CLUBB moments and cloud outputs back to the 13 v1 Registry fields.
  - Computes WRF tendencies by differencing pre/post CLUBB mean state:
    - `RUBLTEN`, `RVBLTEN`
    - `RTHBLTEN`
    - `RQVBLTEN`
    - `RQCBLTEN`
  - Adds fail-fast checks for CLUBB fatal errors, NaNs, grossly unrealistic column values, and cloud fraction outside `[0, 1]`.

Driver wiring:

- `phys/module_pbl_driver.F`
  - The `CLUBBSCHEME` branch now requires `qv_curr`, `qc_curr`, `w`, `z_at_w`, moisture tendencies, and all v1 CLUBB state fields.
  - The branch now calls the active `CLUBB_bl_scheme` instead of the old no-op checkpoint.
  - Missing optional-argument diagnostics were expanded so a bad call path fails clearly.

Test harness:

- `run_mynn_squall2d_cloud_script.sh`
  - `PBL_SCHEME=25` now defaults to active CLUBB validation unless `EXPECT_CLUBB_NOOP=1` is explicitly set.
  - Active CLUBB validation requires key CLUBB fields to become nonzero: `wp2_sgs`, `thlp2_sgs`, `wpthlp_sgs`, `wprtp_sgs`, `up2_sgs`, `vp2_sgs`, `rcm_CLUBB`, and `cf_CLUBB`.
  - `PBLH` activity is now checked for both MYNN and CLUBB runs.

## Current Interface Choices

The adapter is deliberately row-batched but still serial-first. It uses CLUBB's multi-column API over WRF's contiguous `i` direction without importing CAM's broader host complexity.

Provisional mappings:

- WRF `th_phy` and `qc_curr` form CLUBB `thlm`.
- WRF `qv_curr + qc_curr` forms CLUBB `rtm`.
- WRF `pi_phy` is passed as Exner and is used to convert CLUBB liquid potential-temperature changes back to WRF `RTHBLTEN`.
- WRF `rho` is used for both actual and dry-state density placeholders.
- WRF `th_phy` is used as the first dry-state virtual-potential-temperature placeholder.
- WRF `hfx`, `qfx`, and `ust` are converted to CLUBB surface scalar and momentum fluxes.
- WRF `w` is passed on CLUBB momentum levels and averaged to thermodynamic levels.
- CLUBB `rcm` and `cloud_frac` are written to `rcm_CLUBB` and `cf_CLUBB`.
- `PBLH` is currently diagnosed from the highest momentum level with nontrivial `wp2`.

These choices are good enough to prove the computational interface. They should be reviewed before treating the result as physically tuned.

## Intentional Exclusions

Still excluded from v1:

- SILHS and SILHS parameter files.
- CLUBBSTATS runtime output.
- CAM `clubb_mf`.
- CAM host-model wrappers.
- NetCDF stats workflow as a user-facing feature.
- Multi-column batching.
- OpenMP/MPI-specific CLUBB state handling.
- Radiation cloud handoff.
- Ice hydrometeor coupling.
- Restart split validation.

## Parameter And Flag Handling

This step uses CLUBB's API default/static parameter path:

```fortran
call set_default_clubb_config_flags_api(...)
call init_clubb_params_api(1, -99, '', clubb_params_2d)
```

The empty filename path calls CLUBB's built-in default parameter initializer and does not read `tunable_parameters.in` yet. This is a deliberate first-call simplification, but it is not the final configuration surface from the implementation plan.

Next configuration work should add the planned WRF namelist plumbing for:

- `clubb_debug_level`
- `clubb_tunable_parameters_file`
- `clubb_configurable_model_flags_file`

The adapter should then fail early if a user-selected file is missing or unreadable.

## Verification

All verification below used the small serial `EM_SQUALL2D_X` CMake build:

```bash
RUN_MINUTES=20 MIN_HISTORY_TIMES=20 JOBS=4 PBL_SCHEME=25 LABEL=clubb_active ./run_mynn_squall2d_cloud_script.sh
```

CLUBB active result:

- Configure, build, install, `ideal`, and `wrf` completed.
- `wrf.log` reported `SUCCESS COMPLETE WRF`.
- Output:
  `/home/guntherhuebler/Code/WRF/install_squall2d_cloud_gnu13_cpp/test/em_squall2d_x_clubb_active_cloud/wrfout_d01_0001-01-01_00:00:00`
- 21 history records from `0001-01-01_00:00:00` through `0001-01-01_00:20:00`.
- `BL_PBL_PHYSICS=25`.
- Cloud and rain fields became active:
  - `QCLOUD` max `0.00328207 kg/kg`; first above `1e-8` at `00:04:00`.
  - `QRAIN` max `0.00651168 kg/kg`; first above `1e-8` at `00:06:00`.
  - `RAINNC` max `0.102283 mm`; first above `1e-8` at `00:13:00`.
- PBL/surface coupling became active:
  - `PBLH` max `8156.51 m`; first above `1 m` at `00:01:00`.
  - `HFX` max `18.8879 W/m^2`.
  - `QFX` max `0.000139303 kg/m^2/s`.
  - `UST` max `1.04014 m/s`.
- CLUBB state became active:
  - `wpthlp_sgs` min `-0.0226571`, max `0.0163921`.
  - `wprtp_sgs` min `-1.46566e-07`, max `0.000122833`.
  - `wp2_sgs` max `1.5355`.
  - `wp3_sgs` min `-0.00100399`, max `2.74455e-05`.
  - `rtp2_sgs` max `3.18508e-08`.
  - `thlp2_sgs` max `0.00910758`.
  - `rtpthlp_sgs` min `-5.80282e-06`, max `1.38645e-06`.
  - `upwp_sgs` max `1.08188`.
  - `vpwp_sgs` stayed zero, which is expected in this 2D x-z case.
  - `up2_sgs` and `vp2_sgs` max `8.00908`.
  - `rcm_CLUBB` max `0.00391091 kg/kg`.
  - `cf_CLUBB` max `1`.

Grid-orientation correction:

- The WRF adapter runs CLUBB with `l_ascending_grid = .true.`.
- WRF physics arrays are already indexed bottom-to-top: `kts` is near the surface and `kte` is near the model top.
- CLUBB's ascending mode matches this native WRF storage order, so the adapter should not reverse WRF vertical arrays before calling CLUBB.
- CLUBB index `1` is therefore the near-surface level in this WRF adapter, and surface quantities use the `1` end of the CLUBB arrays.
- A descending-grid experiment was tested and passed as a code path, but it added an unnecessary WRF-side index reversal. That experiment has been reverted.
- A fresh validation run passed after restoring WRF-native ascending order:

```bash
RUN_MINUTES=20 MIN_HISTORY_TIMES=20 JOBS=4 PBL_SCHEME=25 LABEL=clubb_ascending_reset ./run_mynn_squall2d_cloud_script.sh
```

- Output:
  `/home/guntherhuebler/Code/WRF/install_squall2d_cloud_gnu13_cpp/test/em_squall2d_x_clubb_ascending_reset_cloud/wrfout_d01_0001-01-01_00:00:00`
- `wrf.log` reported `SUCCESS COMPLETE WRF`.
- 21 history records from `0001-01-01_00:00:00` through `0001-01-01_00:20:00`.
- Selected validator maxima:
  - `QCLOUD` max `0.00328207 kg/kg`.
  - `QRAIN` max `0.00651168 kg/kg`.
  - `RAINNC` max `0.102283 mm`.
  - `PBLH` max `8156.51 m`.
  - `wp2_sgs` max `1.5355`.
  - `thlp2_sgs` max `0.00910758`.
  - `rcm_CLUBB` max `0.00391091 kg/kg`.
  - `cf_CLUBB` max `1`.

I-batched multi-column update:

- The WRF adapter now calls CLUBB's multi-column overload of `advance_clubb_core_api`.
- The batch is one WRF tile row at a time: fixed `j`, columns `i=its:i_end`.
- CLUBB-local arrays are shaped `(ncol,nzt)` for thermodynamic levels and `(ncol,nzm)` for momentum/interface levels.
- `ncol = i_end - its + 1`, so the first dimension is WRF's west-east `i` direction.
- This matches Fortran column-major layout: the `i` batch dimension is contiguous and is the natural vector dimension.
- Packing and unpacking loops are ordered with `i` innermost.
- CLUBB grid setup and row-varying height updates use the matching multi-column `setup_grid_api`, `setup_grid_heights_api`, and `calc_derrived_params_api` overloads.
- A fresh validation run passed:

```bash
RUN_MINUTES=20 MIN_HISTORY_TIMES=20 JOBS=4 PBL_SCHEME=25 LABEL=clubb_i_batch ./run_mynn_squall2d_cloud_script.sh
```

- Output:
  `/home/guntherhuebler/Code/WRF/install_squall2d_cloud_gnu13_cpp/test/em_squall2d_x_clubb_i_batch_cloud/wrfout_d01_0001-01-01_00:00:00`
- `wrf.log` reported `SUCCESS COMPLETE WRF`.
- 21 history records from `0001-01-01_00:00:00` through `0001-01-01_00:20:00`.
- Selected validator maxima:
  - `QCLOUD` max `0.00328207 kg/kg`.
  - `QRAIN` max `0.00651168 kg/kg`.
  - `RAINNC` max `0.102286 mm`.
  - `PBLH` max `8156.51 m`.
  - `wp2_sgs` max `1.53551`.
  - `thlp2_sgs` max `0.00910775`.
  - `rcm_CLUBB` max `0.00391091 kg/kg`.
  - `cf_CLUBB` max `1`.

MYNN comparison run:

```bash
RUN_MINUTES=20 MIN_HISTORY_TIMES=20 JOBS=4 PBL_SCHEME=5 LABEL=mynn ./run_mynn_squall2d_cloud_script.sh
```

MYNN result:

- Configure, build, install, `ideal`, and `wrf` completed.
- `wrf.log` reported `SUCCESS COMPLETE WRF`.
- Output:
  `/home/guntherhuebler/Code/WRF/install_squall2d_cloud_gnu13_cpp/test/em_squall2d_x_mynn_cloud/wrfout_d01_0001-01-01_00:00:00`
- 21 history records from `0001-01-01_00:00:00` through `0001-01-01_00:20:00`.
- `BL_PBL_PHYSICS=5`.
- `QCLOUD` max `0.00384621 kg/kg`.
- `QRAIN` max `0.00670652 kg/kg`.
- `RAINNC` max `0.0733785 mm`.
- `PBLH` max `339.632 m`.
- `QKE` max `18.8047`.

The MYNN and CLUBB results are not expected to match closely in this gate. The useful result is that both schemes use the same WRF harness, both produce cloud/rain, both exercise surface/PBL coupling, and the CLUBB run shows nonzero CLUBB-owned state after the core call.

## Issues Found And Fixed

The first active CLUBB compile attempt failed because `Z_AT_W=grid%z_at_w` was accidentally added twice in the long `pbl_driver` call from `dyn_em/module_first_rk_step_part1.F`. WRF 4.8 already passed `Z_AT_W` later in that argument list. The duplicate keyword was removed; no extra RK-driver change was needed for this part of Step 5.

The first 5-minute active CLUBB smoke run completed and produced nonzero CLUBB state, but the script's squall validation failed because surface rain had not appeared yet. The 20-minute run is the current recommended active CLUBB smoke length because it reaches cloud water, rain water, and accumulated surface rain while remaining cheap.

## Known Limitations

- Parameter and configurable-flag files are not yet read from WRF namelist options.
- `PBLH` is a crude diagnostic based on `wp2`, and the `8156.51 m` max in this squall run is a warning that it should be refined before science use.
- Dry-state density and virtual-potential-temperature inputs are placeholders based on available WRF fields.
- Ice hydrometeors and precipitation covariances are zeroed.
- Large-scale forcing, nudging references, Coriolis, geostrophic winds, and scalar transport are zeroed.
- CLUBB moment restart continuity has not been tested.
- `CLDFRA` remains zero because this harness does not wire CLUBB cloud fraction into WRF's standard `CLDFRA` field or radiation handoff yet; `cf_CLUBB` is the active CLUBB cloud-fraction output for this gate.
- Only serial single-precision `EM_SQUALL2D_X` was tested. MPI, OpenMP, double precision, SCM CLUBB, seabreeze CLUBB, and real-data cases remain untested.

## Recommended Next Gate

Proceed to configuration and restart hardening before broad physics interpretation:

1. Add WRF namelist plumbing for `clubb_debug_level`, `clubb_tunable_parameters_file`, and `clubb_configurable_model_flags_file`.
2. Switch the adapter from API defaults to explicit parameter/config file handling.
3. Add a restart split test for `bl_pbl_physics=25` and decide whether the current 13 Registry fields are enough for restart continuity.
4. Refine or replace the current `PBLH` diagnostic.
5. Add a tighter output-comparison script for MYNN versus CLUBB profiles: theta, qv, qc, winds, vertical velocity, PBL height, surface fluxes, and CLUBB moments.
6. Only after those pass, try MPI and double precision.
