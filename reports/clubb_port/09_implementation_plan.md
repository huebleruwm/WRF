# Plan To Get CLUBB Running In WRF 4.8

## Summary

Implement this in gates, with the first gate proving that current WRF 4.8 can compile and run a cheap SCM case before touching CLUBB. The CLUBB port should be minimal: a WRF PBL option selected by `bl_pbl_physics=25`, using CAM's newer CLUBB core as the source base, old WRF-CLUBB as the WRF adapter reference, and MYNN as both the native WRF comparison path via `bl_pbl_physics=5` and the closest implementation template for WRF-facing PBL plumbing.

V1 explicitly excludes SILHS, CLUBBSTATS, CAM `clubb_mf`, stats-heavy output, radiation cloud handoff unless required for stability, and any broad cleanup unrelated to getting CLUBB running.

## Implementation Plan

### 1. Establish A Baseline WRF Compile And Cheap Smoke Test

Hydrate required WRF submodules first:

```bash
git submodule update --init --recursive
```

This is required before relying on MYNN or the CMake build, because key physics directories are currently uninitialized.

Configure and compile the cheapest CMake target first:

```bash
./configure_new -p GNU -x -d _build_scm_baseline -i "$PWD/install_scm_baseline" -- -DWRF_CORE=ARW -DWRF_NESTING=BASIC -DWRF_CASE=EM_SCM_XY -DUSE_MPI=OFF -DUSE_OPENMP=OFF -DENABLE_CHEM=OFF -DENABLE_KPP=OFF -DENABLE_HYDRO=OFF -DENABLE_CFBM=OFF -DENABLE_CTSM=OFF
./compile_new _build_scm_baseline -j 4
```

If GNU is not available, use the first fully supported serial compiler stanza. If CMake fails for local environment reasons, fall back to classic `./configure` and `./compile -j 4 em_scm_xy`, but keep CMake as the target integration path.

Run `test/em_scm_xy` from the installed test directory, editing only the installed-copy namelist:

- `run_hours = 0`
- `run_minutes = 10`
- `history_interval = 10`
- first run: `bl_pbl_physics = 1`
- second run: `bl_pbl_physics = 5` for MYNN

Baseline success criteria:

- `ideal` and `wrf` complete.
- `wrfinput_d01` and at least one `wrfout` are produced.
- `rsl.error.0000` reports successful completion.
- Logs contain no NaN/Inf/floating exception warnings.
- MYNN SCM either runs cleanly or is recorded as a separate baseline blocker before using it for comparisons.

### 2. Use MYNN As The WRF Integration Template

Before adding CLUBB plumbing, walk the current MYNN implementation and create a short implementation checklist from it. Use MYNN to answer "what does WRF expect a modern PBL scheme to wire up?" rather than to copy MYNN's turbulence closure.

Inspect these current WRF surfaces:

- `Registry/Registry.EM_COMMON`: MYNN state variables, `bl_pbl_physics==5` package allocation, namelist/rconfig options, and restart/history behavior.
- `phys/module_physics_init.F`: MYNN initialization dispatch and surface-layer compatibility checks.
- `phys/module_pbl_driver.F`: MYNN driver signature, optional argument checks, tendency outputs, scalar handling, and debug/fatal-error style.
- `phys/module_physics_addtendc.F`: how MYNN tendencies are applied to WRF prognostic fields.
- `dyn_em/module_first_rk_step_part1.F`: how MYNN state, config flags, and tendencies are passed into `pbl_driver`.
- `phys/MYNN-EDMF`: after submodule hydration, inspect the actual MYNN driver module for input/output conventions and defensive checks.

The CLUBB implementation checklist should explicitly decide, based on MYNN:

- which Registry fields are required for allocation/restart versus diagnostics.
- which namelist settings must be `max_domains` and which can be scalar.
- which fields must be present in the `pbl_driver` interface versus kept inside `module_bl_clubb.F`.
- where CLUBB tendencies enter the WRF add-tendency path.
- what compatibility checks are needed for surface layer, microphysics moisture species, and SCM use.

Success criteria:

- CLUBB has a MYNN-derived wiring checklist before any `CLUBBSCHEME` cases are added.
- Every planned CLUBB touch point has a MYNN analog or an explicit explanation for why CLUBB differs.

### 3. Import CLUBB Core As A Minimal Compile Target

Use CAM's CLUBB core as the v1 source base:

- source reference: `/home/guntherhuebler/Code/cam/src/physics/clubb/src/CLUBB_core`
- do not copy CAM SILHS, `clubb_mf`, or CAM host-model wrappers.

Add a WRF-local CLUBB source area under `phys/clubb/` and wire it into the CMake build behind a `CLUBB` build guard if useful.

Bring in only the parameter files needed by the CLUBB core:

- `tunable_parameters.in`
- `configurable_model_flags.in`
- exclude `silhs_parameters.in`

Add initial build integration before full physics wiring:

- compile CLUBB core modules in correct Fortran module order.
- link LAPACK only if required by the selected core files.
- do not require NetCDF stats libraries for v1.
- keep OpenMP off until serial CLUBB is stable.

Success criteria:

- WRF still compiles with CLUBB sources present.
- Existing non-CLUBB SCM smoke case still runs unchanged.

### 4. Add WRF Registry And Scheme Plumbing

Add CLUBB as a normal WRF PBL scheme:

- use `bl_pbl_physics = 25`
- add `CLUBBSCHEME` through Registry package wiring
- do not add a separate MYNN-vs-CLUBB toggle

Add minimal Registry state for v1 CLUBB restart/state continuity:

- required moments: `wpthlp_sgs`, `wprtp_sgs`, `wp2_sgs`, `wp3_sgs`, `rtp2_sgs`, `thlp2_sgs`, `rtpthlp_sgs`, `up2_sgs`, `vp2_sgs`, `upwp_sgs`, `vpwp_sgs`
- required cloud outputs: `rcm_CLUBB`, `cf_CLUBB`
- defer/drop old SILHS, PDF diagnostics, CLUBBSTATS, and most radiation-only cloud layer fields unless tests prove they are needed.

Add minimal namelist/config surface:

- `clubb_debug_level`
- `clubb_tunable_parameters_file`
- `clubb_configurable_model_flags_file`
- no SILHS or CLUBBSTATS namelist entries.

Wire `CLUBBSCHEME` into the same WRF surfaces MYNN uses, guided by the checklist from step 2:

- physics initialization
- PBL driver select case
- tendency adders
- restart/output allocation through Registry
- SCM namelist/package allocation

First implementation stage may use a temporary no-op `CLUBB_bl_scheme` only to validate Registry, build, and call-path wiring. Remove the no-op behavior before declaring CLUBB functional.

### 5. Implement The Minimal CLUBB Adapter

Implement WRF-facing routines modeled on old WRF:

- `CLUBB_bl_init`
- `CLUBB_bl_scheme`

Keep the adapter shape simple:

- prepare one WRF column at a time.
- convert WRF state to CLUBB mean-state arrays.
- pass grid, timestep, pressure/density, thermodynamics, winds, surface fluxes, and required hydrometeor metadata.
- call `advance_clubb_core_api`.
- translate updated CLUBB means back into WRF tendencies by differencing pre/post state.
- update required CLUBB moment/state arrays for restart continuity.

Use old WRF-CLUBB for WRF-specific mapping and CAM for modern API calling patterns:

- old WRF reference: `module_bl_clubb.F`, especially `CLUBB_bl_scheme`, tendency differencing, and `CLUBB_bl_init`
- CAM reference: `clubb_intr.F90`, especially `clubb_ini_cam`, `clubb_tend_cam`, `setup_grid_api`, and `advance_clubb_core_api`

V1 adapter constraints:

- serial/per-column first.
- no multi-column batching until correctness is established.
- no SILHS.
- no CLUBBSTATS.
- no CAM mass-flux extras.
- no new scalar transport beyond what is required for minimal PBL/cloud coupling.
- fail early with a clear fatal error if required CLUBB parameter files are missing.

### 6. Verification And Test Plan

Gate A: baseline WRF

- Build `EM_SCM_XY`.
- Run 10-minute SCM with default PBL.
- Run 10-minute SCM with MYNN, `bl_pbl_physics=5`.

Gate B: build integration

- Compile WRF with CLUBB core sources present.
- Run default SCM again to prove no existing behavior was broken.

Gate C: WRF plumbing

- Select `bl_pbl_physics=25`.
- Confirm CLUBB init and PBL driver branches are reached.
- Confirm tendencies are applied through the same add-tendency path as other PBL schemes.

Gate D: first real CLUBB run

- Run SCM for 1-3 timesteps with high `clubb_debug_level`.
- Then run 10 minutes with lower debug output.
- Inspect first-bad-timestep behavior if it fails.

Gate E: cheap comparison

- Run identical shortened SCM cases with:
  - default PBL
  - MYNN, `bl_pbl_physics=5`
  - CLUBB, `bl_pbl_physics=25`
- Compare gross profiles for theta, qv, qc, winds, PBL height, cloud fraction, and CLUBB moments.
- This is a sanity comparison, not a bit-for-bit or science-tuning target.

Gate F: restart sanity

- Run one continuous 20-minute CLUBB SCM.
- Run 10 minutes, restart, then another 10 minutes.
- Compare final fields for gross continuity.
- If restart split diverges badly, promote missing CLUBB state fields from diagnostic/deferred to required restart state.

Gate G: more physics-relevant cheap case

- Use `test/em_seabreeze2d_x` after SCM is stable.
- Run short MYNN and CLUBB cases.
- Use this to expose horizontal-domain, surface-flux, and call-order assumptions not visible in SCM.

Gate H: parallelism

- Test 2-rank MPI only after serial CLUBB passes.
- Test OpenMP only after MPI or serial correctness is stable.
- Treat threadprivate/global CLUBB state as a specific risk area.

### 7. Garbage Detection Checks

Apply these checks after every CLUBB run, starting with SCM:

Logs:

- no NaN
- no Inf
- no floating exceptions
- no negative pressure or density warnings
- no runaway CFL/time-step failures

Field sanity:

- pressure and density remain positive
- water species are not materially negative
- cloud fraction remains in `[0, 1]`
- CLUBB variances remain nonnegative within small numerical tolerance
- CLUBB higher moments do not explode by orders of magnitude in one step
- temperature/theta/qv/wind tendencies are finite and not grossly larger than MYNN/default PBL tendencies

Failure localization:

- preserve the first failing namelist, timestep, and column if possible
- add temporary min/max logging around host-to-CLUBB inputs and CLUBB-to-WRF tendencies
- remove or gate verbose logging once the failure mode is understood

## Acceptance Criteria

- Current WRF 4.8 compiles and runs a shortened `em_scm_xy` case before CLUBB changes are evaluated.
- MYNN can be run as `bl_pbl_physics=5` for comparison, or any MYNN blocker is documented separately.
- MYNN's current WRF integration path has been reviewed and reduced to a CLUBB wiring checklist.
- CLUBB builds as part of WRF without SILHS or CLUBBSTATS.
- `bl_pbl_physics=25` reaches `CLUBB_bl_init`, calls `advance_clubb_core_api`, and returns finite WRF tendencies.
- The shortened SCM CLUBB case completes multiple timesteps and writes output.
- A restart split test either passes gross-continuity checks or identifies the exact missing CLUBB restart state.
- The first broader cheap case, `em_seabreeze2d_x`, is attempted after SCM stability.
- No deferred feature is quietly included: SILHS, CLUBBSTATS, CAM `clubb_mf`, and stats NetCDF output remain out of v1.

## Assumptions And Defaults

- Target repo is `/home/guntherhuebler/Code/WRF`, release-v4.8.0.
- Old WRF-CLUBB at `/home/guntherhuebler/Code/wrf/WRF` is a mapping and adapter reference, not a merge source.
- CAM at `/home/guntherhuebler/Code/cam` provides the preferred modern CLUBB core/API reference.
- CMake is the primary build path for the port; classic WRF build is only a baseline fallback.
- CLUBB selection is through WRF's existing PBL namelist selector: MYNN remains `5`, CLUBB uses `25`.
- Correctness comes before batching or performance; per-column CLUBB is the v1 adapter.
