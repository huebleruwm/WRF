# 01 Source Inventory And Pruning Report

## Scope

This report inventories the old WRF-CLUBB implementation and classifies source
groups for a pruned WRF 4.8 CLUBB v1. The target is current WRF 4.8.0 in
`/home/guntherhuebler/Code/WRF`. The old WRF tree is a reference, not a merge
source.

## Current Target Facts

- Current WRF has no CLUBB package or CLUBB source under `phys/`.
- PBL schemes are selected through `bl_pbl_physics` in `Registry/Registry.EM_COMMON`.
- MYNN is the closest WRF-native analog and is package `bl_pbl_physics==5`.
- CAMUWPBL is another existing host-model style adapter and is package `bl_pbl_physics==9`.
- The MYNN source submodule `phys/MYNN-EDMF` is not initialized in this checkout; MYNN integration can still be studied through Registry, `module_pbl_driver.F`, `module_physics_init.F`, `module_physics_addtendc.F`, and `run/README.namelist`.

Key current WRF references:

- `Registry/Registry.EM_COMMON:2489` defines `bl_pbl_physics`.
- `Registry/Registry.EM_COMMON:3227-3241` lists PBL packages.
- `phys/module_pbl_driver.F:1182` starts the PBL `SELECT CASE`.
- `phys/module_pbl_driver.F:1663` calls MYNN.
- `phys/module_pbl_driver.F:1972` calls CAMUWPBL.
- `phys/module_physics_init.F:3887` starts PBL initialization dispatch.
- `phys/module_physics_init.F:4029` initializes MYNN.
- `phys/CMakeLists.txt:24` starts the current physics source list.

Old WRF-CLUBB references that should be treated as source-of-truth for the old
implementation shape:

- `Registry/Registry.EM:23` includes `registry.clubb`.
- `Registry/registry.clubb:253` defines `clubbscheme bl_pbl_physics==25`.
- `phys/module_pbl_driver.F:1242` calls `CLUBB_bl_scheme`.
- `phys/module_bl_clubb.F:1794` calls `advance_clubb_core_api`.
- `phys/module_bl_clubb.F:2255` computes WRF tendencies from updated CLUBB means.
- `phys/module_bl_clubb.F:2500` starts `CLUBB_bl_init`.
- `phys/module_bl_clubb.F:3195` validates `clubb_debug_level`.

## Old WRF-CLUBB Inventory

| Group | Main files | Purpose | v1 decision |
|---|---|---|---|
| WRF CLUBB adapter | `phys/module_bl_clubb.F` | WRF column preparation, CLUBB init, `advance_clubb_core_api` call, WRF tendencies | Keep as reference; rewrite/prune for WRF 4.8 |
| PBL driver hook | `phys/module_pbl_driver.F` old `CASE (CLUBBSCHEME)` | Shows old call signature and required WRF fields | Keep as mapping reference |
| Physics init hook | `phys/module_physics_init.F` old `CLUBB_bl_init` call | Shows old initialization path | Keep as mapping reference |
| Registry package/state | `Registry/registry.clubb`; old `Registry.EM_COMMON` includes | Defines CLUBB state, PDF fields, SILHS fields, namelist options, package 25 | Keep core fields; prune SILHS/stats/test-only fields |
| CLUBB core | `phys/clubb/*.F90` | CLUBB solver and API | Keep concept; prefer current CAM/core source if API/version is newer |
| SILHS core | `phys/silhs/*.F90` | Subcolumn sampling and microphysics coupling | Drop from v1 |
| CLUBB input files | `test/clubb_input/tunable_parameters/*.in` | CLUBB tunable parameters and model flags | Keep tunable/configurable parameter files if needed by chosen core |
| CLUBB stats input | `test/clubb_input/stats/*.in` | CLUBB statistics output configuration | Defer/drop v1 |
| Old CLUBB test namelists | `test/em_quarter_ss/namelist.input.*_clubb`, restart/parallel tests | Useful examples for smoke and restart design | Keep as test references |
| Old run scripts | `test/em_quarter_ss/run_WRF_CLUBB.bash`, `run_me_first.csh` | Development workflow | Defer; do not port directly |
| Test-case physics | old `module_cu_TestCases`, `module_sf_TestCases`, `module_quadratic` in old Makefile | Old idealized forcing/dev infrastructure | Drop unless a later test report proves one case needs it |
| Radiation modifications | old `module_radiation_driver.F` `l_use_cldcov_rcm_lyr` changes | Feeds CLUBB cloud cover and layer condensate to radiation | Defer or keep as optional v1.1 |
| SILHS microphysics coupling | old `module_est_subcol_microphys_tndcy.F` and `solve_em.F` hooks | Interactive/noninteractive SILHS microphysics | Drop v1 |
| MYNN-EDMF submodule | `phys/MYNN-EDMF` in current WRF | Native WRF analog for PBL-plus-cloud/EDMF wiring | Initialize only if deeper MYNN algorithm inspection is needed |

## CAM Reference Inventory

| CAM file/group | Use for WRF port | v1 decision |
|---|---|---|
| `src/physics/cam/clubb_intr.F90` | Modern host adapter pattern: register state, initialize core, prepare columns, call CLUBB, compute tendencies by differencing | Keep as design reference |
| `src/physics/clubb/src/CLUBB_core/*` | Newer CLUBB core and API source | Candidate source base |
| `src/physics/cam/clubb_mf.F90` | Optional CLUBB mass-flux feature | Defer/drop v1 |
| CAM physics buffer registrations | Reference for state persistence and diagnostic classification | Use conceptually; WRF uses Registry instead |
| CAM SILHS/covariance/gravity-wave extras | Fancy features not needed for first WRF port | Drop v1 |

## Pruning Decisions

| Feature | Decision | Reason |
|---|---|---|
| CLUBB as PBL option | Keep | Core goal; map to WRF `bl_pbl_physics`, likely value 25 |
| CLUBB core solver | Keep | Required for `advance_clubb_core_api` |
| WRF adapter | Keep, rewrite | Old adapter is too tied to old WRF signatures |
| Core prognostic CLUBB moments | Keep | Needed for continuity/restart and core call |
| PDF parameter arrays | Defer until API check | Current API still accepts `pdf_params`; may be scratch or restart state depending desired exact restart behavior |
| Radiation cloud handoff | Defer v1 unless cheap | Useful for realism, not needed for first compile/smoke |
| SILHS | Drop | Not needed for minimal CLUBB PBL |
| CLUBBSTATS | Drop v1 | Adds NetCDF/config/output complexity; use WRF diagnostics first |
| Old test-case forcing modules | Drop | Development-specific and not central to CLUBB interface |
| Old passive qv/qc microphysics package | Drop | Test-only feature not required for CLUBB PBL |
| CAM `clubb_mf` | Drop v1 | Extra feature beyond basic CLUBB coupling |

## Implementation Consequence

The old tree should be mined for mappings and algorithms, not merged. The v1
implementation should consist of:

1. A new or heavily pruned `module_bl_clubb.F` adapter.
2. A minimal Registry package for `bl_pbl_physics==25`.
3. CLUBB core source wired into CMake and legacy Makefile if needed.
4. PBL init/call/tendency plumbing modeled after current MYNN and CAMUWPBL wiring.

## Follow-Up Before Porting

Before implementation starts, initialize the WRF submodules if network/local
submodule data are available and inspect `phys/MYNN-EDMF` directly. The current
report already captures MYNN's WRF-facing contract, but the submodule source
will be useful for implementation details such as local clipping, cloud
fraction bounds, tendency limits, and exchange-coefficient diagnostics.
