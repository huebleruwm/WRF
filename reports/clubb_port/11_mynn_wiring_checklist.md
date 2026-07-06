# Step 2 MYNN-To-CLUBB WRF Wiring Checklist

## Status

Step 2 is complete as a planning artifact. Current WRF 4.8 has an active,
hydrated MYNN implementation, and the MYNN squall smoke case confirms the MYNN
PBL path is actually exercised. This report reduces the MYNN WRF-facing pattern
to an implementation checklist for adding CLUBB as `bl_pbl_physics=25`.

This is not a recommendation to copy MYNN physics. MYNN is only the current WRF
template for how a modern PBL scheme is selected, allocated, initialized,
called, and connected to WRF tendencies.

## Executive Decision

Proceed to Step 3: import a minimal CLUBB core compile target.

No WRF wiring blocker was found. The required CLUBB touch points are known:

- `Registry/Registry.EM_COMMON`
- `phys/module_physics_init.F`
- `phys/module_pbl_driver.F`
- `dyn_em/module_first_rk_step_part1.F`
- `phys/module_physics_addtendc.F`
- new `phys/module_bl_clubb.F`
- build files under `phys/`

The main risk is not WRF dispatch. The main risk is CLUBB adapter correctness:
vertical-grid conversion, thermodynamic basis conversion, surface-flux units,
and persistent CLUBB moment initialization/restart state.

## MYNN Wiring Map

| WRF surface | MYNN evidence | CLUBB implication |
| --- | --- | --- |
| PBL selector | `Registry/Registry.EM_COMMON:2489` defines `bl_pbl_physics`; `Registry/Registry.EM_COMMON:3232` maps MYNN to `bl_pbl_physics==5`. | Add CLUBB as the same selector family with `bl_pbl_physics==25`; do not add a separate CLUBB toggle. |
| Package allocation | MYNN package allocates `scalar:qke_adv` and `state:qke,sh3d,sm3d,tsq,qsq,cov,cldfra_bl,qc_bl,qi_bl,el_pbl,tke_pbl`. | Add a CLUBB package that allocates only v1 persistent CLUBB moments and cloud outputs. |
| Namelist options | MYNN options are a mix of `max_domains` and scalar/global options at `Registry/Registry.EM_COMMON:2496-2511`. | CLUBB v1 should keep namelist small: `clubb_debug_level`, optional parameter-file path controls, and no SILHS or CLUBBSTATS options. |
| Physics init import | `phys/module_physics_init.F:2801` imports MYNN driver code. | Add `USE module_bl_clubb, ONLY: CLUBB_bl_init`. |
| Physics init dispatch | `phys/module_physics_init.F:4029-4042` checks compatible surface-layer choices and calls `mynnedmf_init`. | Add `CASE (CLUBBSCHEME)` with surface-layer compatibility checks and `CLUBB_bl_init`. |
| RK timestep pass-through | `dyn_em/module_first_rk_step_part1.F:1164-1167` calls `pbl_driver`; `dyn_em/module_first_rk_step_part1.F:1265-1289` passes MYNN state/config arrays. | Thread CLUBB Registry arrays and CLUBB namelist/config values into this same `pbl_driver` call. |
| PBL driver interface | `phys/module_pbl_driver.F:47-69` exposes MYNN state/config args in `pbl_driver`. | Add a compact CLUBB argument block for persistent CLUBB state and core controls. |
| PBL driver dispatch | `phys/module_pbl_driver.F:1663-1761` validates MYNN optional args, computes `initflag`, and calls `mynnedmf_driver`. | Add `CASE (CLUBBSCHEME)` with presence checks, `initflag`, and call `CLUBB_bl_scheme`. |
| Scheme wrapper style | `phys/MYNN-EDMF/WRF/module_bl_mynnedmf_driver.F90:424-450` loads persistent state; `:543-603` calls the actual MYNN routine; `:615-701` writes outputs/tendencies. | `module_bl_clubb.F` should be the only place that prepares columns, calls `advance_clubb_core_api`, and converts output to WRF fields. |
| Tendency application | `phys/module_physics_addtendc.F:704-760` adds MYNN tendencies to WRF tendency arrays. | Add `CASE (CLUBBSCHEME)` using the MYNN branch shape, including `RTHBLTEN`, `RUBLTEN`, `RVBLTEN`, `RQVBLTEN`, and `RQCBLTEN`. |

## Registry Checklist

### Required package selector

Add a package named `clubbscheme` with `bl_pbl_physics==25`.

Use the old WRF-CLUBB package as a source, but prune it heavily. Old
`registry.clubb:253` includes PDF parameter groups, SILHS-related fields,
radiation-only fields, and many diagnostics. V1 should not copy that full
package.

### Required v1 state

Start with this package state set:

```text
wpthlp_sgs,wprtp_sgs,wp2_sgs,wp3_sgs,
rtp2_sgs,thlp2_sgs,rtpthlp_sgs,
upwp_sgs,vpwp_sgs,up2_sgs,vp2_sgs,
rcm_CLUBB,cf_CLUBB
```

Rationale:

- Old WRF persisted the main CLUBB moments and cloud outputs in
  `registry.clubb:25-38`.
- CAM persists equivalent CLUBB moments and cloud outputs in pbuf fields in
  `clubb_intr.F90:584-613`.
- CLUBB mean-state snapshots such as `thlm_3d`, `rtm_3d`, `um_3d`, and `vm_3d`
  do not need Registry state. Old WRF kept them as local adapter arrays in
  `module_bl_clubb.F:812-820` and used them only to calculate tendencies.

### Defer from v1

Do not include these in the first functional compile/run gate:

- `pdf_params_CLUBB`
- `pdf_params_zm_CLUBB`
- SILHS fields
- CLUBBSTATS fields/options
- `cldcov_CLUBB`
- `rcm_lyr_CLUBB`
- radiation-only handoff fields
- hydrometeor-number and aerosol coupling fields

Add deferred fields only if the first real CLUBB run, restart split, or selected
core API proves they are required.

### Namelist policy

Use WRF's existing `bl_pbl_physics` for scheme choice:

```fortran
bl_pbl_physics = 25
```

Add only minimal CLUBB controls:

- `clubb_debug_level`: scalar/global is sufficient because CLUBB core settings
  are process-global in the old adapter and CAM initialization path.
- optional parameter/config path controls if hardcoded paths are not acceptable.

Do not add SILHS, stats, sample-column, or CAM mass-flux namelist controls in
v1.

## Initialization Checklist

Mirror MYNN's init responsibilities, not its internal physics:

- [ ] Add `USE module_bl_clubb, ONLY: CLUBB_bl_init` near the MYNN import in
  `phys/module_physics_init.F`.
- [ ] Add `CASE (CLUBBSCHEME)` in the PBL init select.
- [ ] Require a surface layer that can provide usable `HFX`, `QFX`, and `UST`.
  For v1, allow the same practical set as MYNN: `sf_sfclay_physics` 1, 2, or 5.
- [ ] Reject known incompatible urban combinations only if current WRF checks
  require it for PBL schemes using those surface fields.
- [ ] Call `CLUBB_bl_init` with WRF tendency arrays and persistent CLUBB state.
- [ ] Initialize persistent CLUBB moments on cold start.
- [ ] On restart, trust WRF restart state for CLUBB moments and do not overwrite
  it.
- [ ] Initialize CLUBB core parameters once per process, while allowing per-domain
  state arrays to be initialized independently.
- [ ] Fail early if required CLUBB parameter files are missing.

MYNN evidence: `mynnedmf_init` zeroes tendency arrays on non-restart at
`phys/MYNN-EDMF/WRF/module_bl_mynnedmf_driver.F90:47-60`. Old CLUBB evidence:
`CLUBB_bl_init` uses a first-call guard for core setup and then initializes
domain state, with setup/check/debug APIs near
`/home/guntherhuebler/Code/wrf/WRF/phys/module_bl_clubb.F:3186-3295`.

## PBL Driver Checklist

### Interface additions

Add a small CLUBB block to `pbl_driver`, analogous to the MYNN block at
`phys/module_pbl_driver.F:47-69`.

Expose these through `pbl_driver`:

- Persistent CLUBB moments/cloud outputs from Registry.
- CLUBB namelist/config controls.
- Existing WRF host fields already available in `pbl_driver`: `u_phy`, `v_phy`,
  `w`, `th_phy`, `rho`, `p_phy`, `pi_phy`, `t_phy`, `dz8w`, `z`, `p8w`, `psfc`,
  `hfx`, `qfx`, `ust`, `dx`, `dy`, `qv_curr`, `qc_curr`, and moisture flags.
- Existing WRF tendency arrays: `RUBLTEN`, `RVBLTEN`, `RTHBLTEN`, `RQVBLTEN`,
  `RQCBLTEN`, and optionally `RQIBLTEN` if ice is included later.

Keep these inside `module_bl_clubb.F`, not in the `pbl_driver` interface:

- CLUBB column work arrays.
- Vertical grid conversion arrays.
- WRF-to-CLUBB thermodynamic basis conversion arrays.
- CLUBB API `err_info` objects.
- Local pre/post mean snapshots used to difference tendencies.

### Dispatch behavior

Add `CASE (CLUBBSCHEME)` beside MYNN's case.

The case should:

- [ ] Use `CALL wrf_debug(100,'in CLUBB PBL')`.
- [ ] Compute `initflag` from `itimestep==1`, matching MYNN's pattern at
  `phys/module_pbl_driver.F:1677-1681`.
- [ ] Use `PRESENT(...)` checks for all optional CLUBB state arguments.
- [ ] Fatal with a useful message if required arguments are absent, following
  MYNN's presence diagnostic/fatal style at `phys/module_pbl_driver.F:1773-1809`.
- [ ] Call `CLUBB_bl_scheme`.
- [ ] Do no CLUBB physics in `module_pbl_driver.F`; keep it as dispatch and
  host wiring only.

### Scalar handling

MYNN has extra scalar-number/aerosol handling after the driver call at
`phys/module_pbl_driver.F:1812-1865`. CLUBB v1 should not include equivalent
number/aerosol scalar handling. Return only water vapor and cloud-water
tendencies until the minimal run is stable.

## Adapter Checklist

Create `phys/module_bl_clubb.F` as a pruned WRF adapter.

It should use old WRF-CLUBB for WRF-specific mapping and CAM for the modern core
API. The target adapter shape is:

1. Validate required input fields and dimensions.
2. Loop over WRF columns per tile.
3. Convert WRF mass/interface levels into CLUBB `zt`/`zm`.
4. Convert WRF state to CLUBB mean basis:
   - `th_phy`, `qv_curr`, `qc_curr` to `thlm` and `rtm`.
   - `u_phy`, `v_phy` to CLUBB winds.
   - `rho`, pressure, Exner, and dry static density terms into the API basis.
5. Convert WRF surface fluxes:
   - `HFX` to kinematic heat flux.
   - `QFX` to kinematic moisture flux.
   - `UST` to momentum flux constraints.
6. Load persistent CLUBB moments/cloud state from Registry arrays.
7. Call `advance_clubb_core_api`.
8. Store updated CLUBB moments/cloud outputs back to Registry arrays.
9. Convert updated CLUBB means to WRF tendencies by differencing pre/post means.
10. Fatal on CLUBB fatal error codes with column, domain, timestep, and API error
    header/body.

Old WRF calls `advance_clubb_core_api` at
`/home/guntherhuebler/Code/wrf/WRF/phys/module_bl_clubb.F:1794`. Old WRF
computes WRF tendencies from updated means in `output_tendencies`, especially
`module_bl_clubb.F:2326-2390`. CAM computes the same kind of host tendencies by
differencing updated CLUBB means in `clubb_intr.F90:3938-3942`.

## Tendency-Application Checklist

Add a new `CASE (CLUBBSCHEME)` to `phys/module_physics_addtendc.F`.

Use MYNN's branch at `phys/module_physics_addtendc.F:704-760` as the starting
shape:

- [ ] Add `RTHBLTEN` to `rt_tendf`.
- [ ] Add `RUBLTEN` to `ru_tendf`.
- [ ] Add `RVBLTEN` to `rv_tendf`.
- [ ] Add `RQVBLTEN` to `moist_tendf(...,P_QV)`.
- [ ] Add `RQCBLTEN` to `moist_tendf(...,P_QC)` when `adv_moist_cond` is true.
- [ ] Add `RQCBLTEN` to the appropriate total-water scalar path only if the
  selected moisture configuration uses total-water scalar transport.
- [ ] Keep `RQIBLTEN` zero or absent in v1 unless ice coupling is deliberately
  included.

This point must not be skipped. A CLUBB adapter can produce valid `RQCBLTEN`,
but WRF will not apply it unless `module_physics_addtendc.F` has a CLUBB branch.

## RK Driver Pass-Through Checklist

Add CLUBB arguments to the existing `pbl_driver` call in
`dyn_em/module_first_rk_step_part1.F`, near the MYNN block at
`dyn_em/module_first_rk_step_part1.F:1265-1289`.

Required pass-through:

- Persistent CLUBB state arrays.
- CLUBB namelist/config fields.
- Existing moisture arrays and flags are already passed for all PBL schemes;
  make sure CLUBB uses the same `qv_curr`, `qc_curr`, `F_QV`, and `F_QC` path.
- SCM forcing arguments should remain available to CLUBB, but v1 can zero or
  ignore unsupported forcing components until SCM CLUBB smoke is stable.

## Compatibility Decisions

| Topic | V1 decision |
| --- | --- |
| Scheme selector | Use `bl_pbl_physics=25`. |
| MYNN comparison | Keep MYNN as `bl_pbl_physics=5`; use the existing squall harness for cloud/PBL smoke comparison. |
| Surface layer | Require `sf_sfclay_physics` 1, 2, or 5 for v1. The MYNN squall baseline uses 5. |
| Surface model | No special hard requirement beyond producing finite `HFX`, `QFX`, and `UST`; use existing WRF combinations first. |
| Microphysics | For the first cloud-producing comparison, require `QCLOUD` support via `F_QC`; defer no-QC special handling. |
| Ice | Defer CLUBB ice tendency coupling in v1 unless the chosen CLUBB core requires it. |
| Radiation cloud fraction | Defer. Do not require global `CLDFRA` for the first smoke/comparison tests. |
| SILHS | Drop. |
| CLUBBSTATS | Drop. |
| CAM `clubb_mf` | Drop. |
| Multi-column API | Defer. Start per-column for correctness. |
| OpenMP | Defer. Current core/global state and old threadprivate behavior need review first. |

## Implementation Order For Step 3 And Step 4

1. Import the chosen CLUBB core under a WRF-local source area, preferably
   `phys/clubb/`, and wire it into CMake without calling it from WRF physics yet.
2. Compile WRF with the CLUBB core source present to solve Fortran module order,
   kind/precision, LAPACK, and parameter-file issues before touching WRF PBL
   dispatch.
3. Run the existing MYNN squall smoke again to prove non-CLUBB behavior was not
   broken by source/build changes.
4. Add a no-physics CLUBB package skeleton:
   - `CLUBBSCHEME` constant through Registry package.
   - minimal CLUBB Registry state.
   - no live CLUBB core call yet.
5. Add `module_bl_clubb.F` with `CLUBB_bl_init` and `CLUBB_bl_scheme` stubs that
   zero tendencies and fatal clearly if a real CLUBB run reaches the adapter
   before the core call is enabled.
6. Add WRF plumbing:
   - `module_physics_init.F`
   - `module_pbl_driver.F`
   - `module_physics_addtendc.F`
   - `dyn_em/module_first_rk_step_part1.F`
7. Compile to prove Registry and WRF plumbing are coherent.
8. Replace stubs with real CLUBB core calls.
9. Run `PBL_SCHEME=25 LABEL=clubb ./run_mynn_squall2d_cloud_script.sh` once the
   core call is live.

## Step 2 Acceptance Check

- Every planned CLUBB WRF touch point has a MYNN analog.
- Every intentional CLUBB difference is identified.
- The required Registry state set is pruned relative to old WRF-CLUBB.
- The tendency application location is explicit.
- The init and surface-layer responsibilities are explicit.
- The next implementation step is source import/build integration, not more
  architecture research.
