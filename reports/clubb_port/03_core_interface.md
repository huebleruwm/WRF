# 03 CLUBB Core Interface Report

## Interface Model

The CLUBB port should be designed as a narrow adapter:

1. Gather one WRF tile/column state.
2. Convert WRF fields to CLUBB basis and vertical grids.
3. Call `setup_grid_api`/`calc_derrived_params_api` as needed.
4. Call `advance_clubb_core_api`.
5. Convert updated CLUBB means and cloud outputs back to WRF BL tendencies.
6. Store persistent CLUBB moments for the next timestep/restart.

Everything outside this flow is interface plumbing.

## Old WRF Interface

Old WRF exposes two public routines in `phys/module_bl_clubb.F`:

- `CLUBB_bl_scheme` at old `phys/module_bl_clubb.F:326`.
- `CLUBB_bl_init` at old `phys/module_bl_clubb.F:2500`.

The old PBL driver calls `CLUBB_bl_scheme` in `phys/module_pbl_driver.F:1242`.
The old core call is at `phys/module_bl_clubb.F:1794`.

Important old interface behavior:

- It loops over WRF columns and calls CLUBB per column.
- It uses WRF arrays as persistent storage for CLUBB moments.
- It computes tendencies by differencing updated CLUBB means against old state.
- It contains SILHS and CLUBBSTATS sections that should be removed or left disabled for v1.
- It initializes CLUBB core only on the first call to `CLUBB_bl_init`, because the old core allocated global structures.

## CAM Interface

CAM references:

- `src/physics/cam/clubb_intr.F90:1450` starts `clubb_ini_cam`.
- `src/physics/cam/clubb_intr.F90:2094` starts `clubb_tend_cam`.
- `src/physics/cam/clubb_intr.F90:3166` calls `setup_grid_api`.
- `src/physics/cam/clubb_intr.F90:3179` calls `calc_derrived_params_api`.
- `src/physics/cam/clubb_intr.F90:3537` calls multi-column `advance_clubb_core_api`.

Useful CAM patterns:

- Treat host state conversion and tendency differencing as adapter work.
- Refresh grid metadata at runtime because host vertical metrics can change.
- Keep CLUBB state in host-managed buffers.
- Use multi-column API for performance after correctness is established.

CAM features to avoid in v1:

- `clubb_mf`.
- gravity-wave covariance forcing.
- SILHS covariance/microphysics extras.
- CAM-specific physics buffer mechanics.

## API Source Recommendation

Use the CAM CLUBB core source as the preferred starting point if it compiles
cleanly in WRF, because it is newer and has the same single-column and
multi-column API family as the old WRF core:

- `advance_clubb_core_api_single_col`
- `advance_clubb_core_api_multi_col`
- `setup_grid_api_single_col`
- `setup_grid_api_multi_col`
- `calc_derrived_params_api_single_col`
- `calc_derrived_params_api_multi_col`

Old WRF should provide WRF-specific field conversions, not the core source of
truth.

## v1 Adapter Shape

Recommended v1 routines:

- `wrf_clubb_init(config_flags, restart, allowed_to_read, wrf_state_arrays, domains)`
- `wrf_clubb_advance(dt, wrf_column_or_tile_state, wrf_clubb_state, tendencies, diagnostics)`
- `wrf_clubb_check_state(label, column, fields)` for debug/garbage detection

These can be implemented inside a WRF-style module named `module_bl_clubb.F`,
but the internal names should make the adapter boundary clear.

## Concrete v1 Advance Phases

For each active WRF tile/column:

1. **Snapshot old host state**: copy or reference old `u`, `v`, theta, vapor,
   cloud water, and CLUBB means before mutation.
2. **Build height arrays**: compute momentum/interface heights from WRF
   geopotential and thermodynamic/mass heights as midpoint values.
3. **Refresh CLUBB grid**: call `setup_grid_api` if dimensions or height
   arrays changed; call `calc_derrived_params_api` for the active grid.
4. **Convert means**: map WRF `th_phy`, `qv_curr`, and `qc_curr` into CLUBB
   `thlm` and `rtm`; map winds into `um`/`vm`.
5. **Prepare forcing arrays**: zero large-scale and scalar forcings by default;
   fill SCM forcing only for cases that provide it.
6. **Prepare surface boundary conditions**: convert `hfx`, `qfx`, and `ust`
   into `wpthlp_sfc`, `wprtp_sfc`, `upwp_sfc`, and `vpwp_sfc`.
7. **Prepare hydrometeor metadata**: v1 should include cloud water and zero or
   omit unsupported hydrometeor forcing arrays according to the selected CLUBB
   API.
8. **Call CLUBB**: call `advance_clubb_core_api`, capture `err_info`, and fatal
   on CLUBB fatal errors with column/timestep context.
9. **Postprocess outputs**: bound-check cloud fraction, cloud water, and
   variances; store persistent moments back into WRF Registry arrays.
10. **Compute WRF tendencies**: difference updated `um`, `vm`, `thlm`, `rtm`,
    and `rcm` against the old host state to fill `R*BLTEN`.

This ordering makes the adapter debuggable: every bad value can be traced to
pre-conversion host state, CLUBB input, CLUBB output, or WRF tendency
translation.

## Single-Column Versus Multi-Column

Decision for v1: use single-column or simple per-column calls first.

Reason:

- Old WRF already proves a per-column adapter model.
- Per-column code is easier to validate against old WRF logic.
- WRF tile loops and domain indexing are already complex.
- CAM-style batching is a performance optimization, not the first correctness risk.

Deferred v2: pack WRF tile columns into the multi-column CLUBB API after the v1
answers tendency correctness, restart behavior, and physics ordering.

## State Ownership

Use WRF Registry arrays as owner of persistent CLUBB state. Local adapter arrays
should be scratch unless they are explicitly classified as restart state in
`02_registry_field_classification.csv`.

Suggested ownership split:

- WRF owns persistent means/moments/cloud fields through Registry.
- CLUBB core owns constants, tunable parameters, and internal temporary solver
  state.
- The adapter owns conversion scratch arrays, zero/default forcing arrays, and
  diagnostic checks.
- No SILHS or CLUBBSTATS object should own state in v1.

## Required Adapter Responsibilities

The adapter must own:

- WRF-to-CLUBB basis conversion: theta/qv/qc to theta-l/rt.
- WRF-to-CLUBB vertical grid mapping: WRF mass/interface levels to CLUBB `zt`/`zm`.
- Surface flux conversion: WRF flux units to kinematic CLUBB fluxes.
- Hydrometeor metadata setup for at least cloud water.
- Zero/default forcings for unsupported large-scale, scalar, and eddy-diffusion scalar inputs.
- Error conversion from CLUBB `err_info` to `wrf_error_fatal`.
- Tendency differencing back to WRF arrays.
- Optional diagnostics for PBL height, exchange coefficients, cloud fraction, and moments.

## OpenMP And Nested-Domain Caution

Old WRF-CLUBB uses module-level state and threadprivate declarations. Before
OpenMP tests, the v1 adapter should prove that any module-level `grid`,
statistics, metadata, or configuration variables are either immutable after
setup, threadprivate, or passed explicitly. Nested domains must not overwrite a
global grid in a way that changes another active domain's CLUBB call.

## Non-Responsibilities For v1

The adapter should not implement:

- SILHS.
- CLUBBSTATS output files.
- CAM `clubb_mf`.
- WRF chemistry/aerosol scalar mixing.
- radiation cloud coupling unless explicitly enabled after the smoke path works.
