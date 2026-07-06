# 08 Final Synthesis Report

## Decision

Proceed with a minimal CLUBB PBL option for WRF 4.8.0.

Do not merge old WRF-CLUBB directly. Use:

- old WRF-CLUBB for WRF-specific variable mapping and tendency logic.
- CAM for modern CLUBB core/interface patterns.
- current WRF as the target truth.
- MYNN as the WRF-native comparison and wiring reference.

## v1 Scope

Implement:

- CLUBB as `bl_pbl_physics=25`.
- A pruned WRF adapter around `advance_clubb_core_api`.
- Required CLUBB moment/cloud state in Registry.
- PBL init and call dispatch in current WRF 4.8.
- WRF BL tendencies by differencing updated CLUBB means.
- Minimal namelist/configuration for CLUBB debug level and parameter files.
- CMake integration for CLUBB core and adapter.
- Cheap smoke, MYNN comparison, restart, and garbage-detection tests.

Exclude from v1:

- SILHS.
- CLUBBSTATS output.
- old development/test-case modules.
- old passive qv/qc microphysics package.
- interactive SILHS microphysics.
- CAM `clubb_mf`.
- radiation cloud handoff unless v1 smoke is already stable and the added fields are trivial.

## Proposed Registry State

Required v1 persistent state:

```text
wpthlp_sgs,wprtp_sgs,wp2_sgs,wp3_sgs,rtp2_sgs,thlp2_sgs,
rtpthlp_sgs,up2_sgs,vp2_sgs,upwp_sgs,vpwp_sgs,rcm_CLUBB,cf_CLUBB
```

Useful diagnostics to add after first compile if low-risk:

```text
wpthvp_sgs,wp2thvp_sgs,rtpthvp_sgs,thlpthvp_sgs,wprcp_sgs,wpthp_sgs
```

Defer/API-dependent:

```text
wp2rtp_sgs,wp2thlp_sgs,uprcp_sgs,vprcp_sgs,wp4_sgs,wpup2_sgs,
wpvp2_sgs,wp2up2_sgs,wp2vp2_sgs,rc_coef_CLUBB,ice_supersat_frac_CLUBB,
pdf_params_CLUBB,pdf_params_zm_CLUBB
```

Drop:

```text
all SILHS fields, thlprcp_CLUBB, th_rad_CLUBB
```

## Adapter Shape

Create a WRF adapter that:

- validates required optional arguments like MYNN does.
- initializes CLUBB global/core state once and domain state safely.
- prepares WRF columns by converting theta/qv/qc to theta-l/rt.
- maps WRF vertical levels to CLUBB `zt`/`zm`.
- converts surface fluxes to CLUBB kinematic fluxes.
- zeroes unsupported forcings/scalars in v1.
- calls `advance_clubb_core_api`.
- converts CLUBB outputs to `RUBLTEN`, `RVBLTEN`, `RTHBLTEN`, `RQVBLTEN`, `RQCBLTEN`.
- records enough diagnostics to locate the first bad timestep.

Start with per-column calls. Defer multi-column packing until after correctness
and restart behavior are understood.

## WRF Touch Points

Required:

- `Registry/Registry.EM_COMMON` and possibly `Registry/registry.clubb`.
- `phys/module_bl_clubb.F`.
- `phys/module_physics_init.F`.
- `phys/module_pbl_driver.F`.
- `dyn_em/module_first_rk_step_part1.F`.
- `phys/module_physics_addtendc.F`, only if package 25 is not covered by generic PBL tendency handling.
- `phys/CMakeLists.txt`.

Likely optional:

- `phys/Makefile` and dependency files for legacy compile support.
- `phys/module_radiation_driver.F` for deferred cloud/radiation handoff.

Implementation detail: add an explicit `CASE (CLUBBSCHEME)` to
`phys/module_physics_addtendc.F` by copying an existing BL branch. Current WRF
enumerates PBL schemes in that routine; package 25 should not rely on an
implicit default path.

## Namelist Defaults

Use:

```text
bl_pbl_physics = 25
clubb_debug_level = 1
```

Prefer configurable parameter-file paths instead of hard-coding
`../clubb_input/tunable_parameters/tunable_parameters.in`.

Use MYNN comparison runs with:

```text
bl_pbl_physics = 5
```

## Test Sequence

1. Build WRF with CLUBB sources included.
2. Run a MYNN baseline on the cheapest viable setup, preferably `test/em_scm_xy` if forcing files are present.
3. Run the same setup with CLUBB.
4. Run `test/em_seabreeze2d_x` with MYNN and CLUBB for a more physics-relevant surface/PBL comparison.
5. Run a restart split test on the cheapest passing CLUBB case.
6. Run one small parallel decomposition check.
7. Add radiation/cloud handoff only after the above passes.

Minimum garbage checks:

- finite state and tendencies.
- positive pressure and density.
- cloud fraction in `[0,1]`.
- severe negative water and negative variance detection.
- conservative tendency magnitude thresholds.
- first bad timestep reporting with location and variable name.

## Main Risks

| Risk | Response |
|---|---|
| WRF 4.8 driver signatures differ from old WRF | Rewrite adapter against current WRF, do not merge old files |
| CLUBB API version mismatch | Choose one CLUBB core source first, preferably CAM/core, then adapt wrapper |
| Registry state too small for restart | Start minimal; use restart split test to promote PDF/higher-order fields if needed |
| Build dependency order | Add CMake source list early and compile before broad code edits |
| MYNN source unavailable in checkout | Use current MYNN integration surfaces now; initialize submodule before deeper algorithm comparison |
| Physics handoff ambiguity | Keep radiation/SILHS/mass-flux extras out of v1 |
| OpenMP/global state | Validate single-thread first; review `threadprivate`/global `grid` before threaded runs |

## Implementation Readiness

An implementer can start with:

1. Vendor or copy the chosen CLUBB core under `phys/`.
2. Add a minimal `module_bl_clubb.F` adapter using old WRF conversion logic and CAM initialization/core-call patterns.
3. Add package 25 and required Registry state.
4. Wire `module_physics_init.F` and `module_pbl_driver.F`.
5. Compile before adding optional diagnostics.
6. Run the test sequence above.

First implementation checkpoint:

- CLUBB package appears in generated `module_state_description`.
- `bl_pbl_physics=25` reaches `module_physics_init.F` and `module_pbl_driver.F`.
- CLUBB adapter can be called with all forcings zeroed except host mean state
  and surface fluxes.
- one smoke run reaches multiple PBL calls and fails only on explicit CLUBB
  checks or passes finite-state checks.

The recommended path is a small, correct CLUBB PBL first. Performance,
multi-column batching, radiation coupling, richer diagnostics, and SILHS remain
separate later decisions.
