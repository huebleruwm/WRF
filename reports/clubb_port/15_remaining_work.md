# Remaining Work For WRF-CLUBB V1

## Current Status

The port has passed the first active-physics milestone.

WRF can now select `bl_pbl_physics=25`, enter the CLUBB PBL driver branch, prepare WRF columns, call `advance_clubb_core_api`, translate updated CLUBB mean state back into WRF tendencies, write nonzero CLUBB SGS/cloud fields to history output, and run the cheap squall MYNN-vs-CLUBB harness.

This means CLUBB is running in the narrow technical sense. The remaining work is mostly configuration, restart validation, broader test coverage, and physics hardening.

## What Is Already Done

- CLUBB core sources are imported under `phys/clubb/`.
- CMake builds the CLUBB core with WRF.
- `CLUBB_REAL_TYPE` follows WRF's existing `RWORDSIZE` precision control.
- WRF recognizes `bl_pbl_physics=25` as `CLUBBSCHEME`.
- Minimal CLUBB Registry state is allocated and written:
  - `wpthlp_sgs`
  - `wprtp_sgs`
  - `wp2_sgs`
  - `wp3_sgs`
  - `rtp2_sgs`
  - `thlp2_sgs`
  - `rtpthlp_sgs`
  - `upwp_sgs`
  - `vpwp_sgs`
  - `up2_sgs`
  - `vp2_sgs`
  - `rcm_CLUBB`
  - `cf_CLUBB`
- `module_physics_init`, `module_pbl_driver`, `module_physics_addtendc`, and the RK driver are wired for CLUBB.
- The WRF adapter calls the multi-column CLUBB API by WRF `j` row, batching over contiguous `i`.
- WRF's native bottom-to-top vertical orientation is used with `l_ascending_grid = .true.`.
- The adapter now writes CLUBB cloud fraction into WRF `CLDFRA`.
- Dry-state density and virtual-potential-temperature inputs have been improved from the first placeholder implementation.
- `PBLH` is no longer the raw highest-`wp2` diagnostic, though it remains provisional.
- The current cheap squall harness has successful MYNN and CLUBB outputs.

## Highest Priority Remaining Work

### 1. Add WRF Namelist And Parameter-File Plumbing

The adapter still initializes CLUBB using built-in/default API behavior:

```fortran
call set_clubb_debug_level_api(0)
call init_clubb_params_api(ncol, -99, '', clubb_params)
```

This should be replaced with explicit WRF configuration.

Add Registry namelist options:

- `clubb_debug_level`
- `clubb_tunable_parameters_file`
- `clubb_configurable_model_flags_file`

Then pass those options from WRF `config_flags` into `CLUBB_bl_init` or `CLUBB_bl_scheme`.

The adapter should:

- use `clubb_debug_level` in `set_clubb_debug_level_api`.
- read user-selected CLUBB parameter/config files.
- fail early with a clear WRF fatal error if a requested file is missing or unreadable.
- retain sensible defaults pointing at the WRF-local `phys/clubb/input/parameter_and_flag_configs/default/` files.

This is the next best step because it turns the current hard-coded smoke adapter into a reproducible WRF scheme.

### 2. Add Restart Split Validation

The current Registry fields are restart-capable, but continuity has not been proven.

Run:

- one continuous short CLUBB case.
- one split case with restart at the midpoint.
- compare the final outputs.

Minimum comparison fields:

- `T`
- `QVAPOR`
- `QCLOUD`
- `U`
- `V`
- `W`
- `PBLH`
- `CLDFRA`
- all 13 CLUBB Registry fields.

If the split run diverges badly immediately after restart, promote missing CLUBB state from deferred/diagnostic to required restart state. The likely candidates are PDF-related state or additional higher-order moments, but this should be evidence-driven.

### 3. Broaden The Test Matrix

Current proof is serial, single-precision, idealized `EM_SQUALL2D_X`.

Still needed:

- SCM CLUBB smoke if the SCM setup remains practical.
- seabreeze MYNN-vs-CLUBB comparison.
- longer cheap squall run.
- 2-rank MPI check.
- double-precision build and run.
- eventually OpenMP, only after reviewing CLUBB global/module state.

The priority order should be:

1. current squall harness with explicit parameter files.
2. current squall restart split.
3. seabreeze MYNN and CLUBB.
4. 2-rank MPI squall.
5. double precision squall.
6. SCM or real-case tests after the above are stable.

### 4. Improve Automated Output Comparison

The current validator catches basic garbage and confirms nonzero CLUBB state. It should be extended into a small comparison tool for paired MYNN and CLUBB outputs.

Compare time series and profiles for:

- theta or perturbation potential temperature.
- water vapor.
- cloud water.
- rain water.
- winds.
- vertical velocity.
- `PBLH`.
- `CLDFRA`.
- surface fluxes: `HFX`, `QFX`, `UST`.
- CLUBB moments and cloud outputs.

This comparison should not require MYNN and CLUBB to match closely. It should catch explosions, missing coupling, all-zero outputs, sign errors, and obvious timestep-to-timestep discontinuities.

### 5. Physics Hardening

The current adapter is intentionally minimal. Before treating it as a science implementation, the following choices need review:

- Coriolis, geostrophic wind, reference profiles, and nudging profiles are zeroed.
- Ice hydrometeors are not coupled.
- Precipitation covariances are zeroed.
- Scalar transport beyond the minimal moisture/cloud path is absent.
- `PBLH` is still provisional and should be checked against MYNN-style behavior and physical expectations.
- Surface flux conversion should be reviewed across land and water points.
- Large-scale forcing behavior should be reviewed before real-data cases.
- Nested domains and changing tile widths are not supported because CLUBB setup is module-global.

These are not blockers for the current idealized smoke harness, but they are blockers for calling the port physically complete.

## Stale Report Notes

`reports/clubb_port/14_step5_minimal_clubb_adapter.md` is useful but now stale in a few places.

Known stale points:

- It says `CLDFRA` remains zero and is not wired. Current code writes `cldfra(i,k,j) = cf_CLUBB(i,k,j)`.
- It describes `PBLH` as the highest momentum level with nontrivial `wp2`. Current code uses a more elaborate theta-v/TKE diagnostic.
- It says dry-state density and virtual-potential-temperature inputs are placeholders. They have been improved, though they still deserve physics review.
- It lists multi-column batching as excluded from v1. Current code now batches over WRF `i` for each `j` row.

Before sharing the report packet as authoritative implementation documentation, update the step 5 report or add a superseding step 6 report.

## Recommended Next Gate

Proceed with configuration and restart hardening:

1. Add `clubb_debug_level`, `clubb_tunable_parameters_file`, and `clubb_configurable_model_flags_file`.
2. Switch from API default parameter initialization to explicit parameter/config file handling.
3. Run the existing squall CLUBB smoke case with the explicit files.
4. Add and run a restart split test.
5. Use the restart result to decide whether the current 13 Registry fields are enough.

After that, move to seabreeze, MPI, and double precision.

## Completion Standard For V1

Minimal WRF-CLUBB v1 should not be considered complete until:

- CLUBB configuration is controlled through WRF namelist options.
- CLUBB parameter/config files are explicitly handled and validated.
- the current squall MYNN-vs-CLUBB harness passes with explicit files.
- restart split behavior is understood.
- at least one broader idealized PBL case has passed.
- one small MPI run has passed.
- one double-precision build/run has passed or a concrete blocker is documented.
- known stale reports have been updated.
