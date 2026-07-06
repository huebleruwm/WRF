# 05 Namelist And Initialization Report

## Minimal v1 Namelist Surface

Use WRF's existing PBL selector:

```text
bl_pbl_physics = 25
```

Add minimal CLUBB options:

| Option | Registry group | Default | v1 decision |
|---|---|---:|---|
| `clubb_debug_level` | `time_control` or `physics` | `0` or `1` | Keep |
| `clubb_tunable_parameters_file` | `physics` | `clubb_input/tunable_parameters/tunable_parameters.in` | Prefer adding if path handling is not hard-coded |
| `clubb_configurable_model_flags_file` | `physics` | `clubb_input/tunable_parameters/configurable_model_flags.in` | Add only if chosen core needs separate file |
| `l_use_cldcov_rcm_lyr` | `physics` | `.false.` for v1 | Defer unless radiation handoff is implemented |

Do not add SILHS or CLUBBSTATS namelist options in v1.

Decision detail:

- Put `clubb_debug_level` in the same Registry namelist group as old WRF
  (`time_control`) if backward compatibility with old namelists matters.
- Put file-path options in `physics`, because they configure the selected PBL
  scheme rather than run timing.
- Use explicit file-path namelist options instead of hard-coded relative paths
  if WRF Registry string handling is acceptable; otherwise document the exact
  expected runtime path and fail early if files are missing.

## Old WRF Initialization Behavior

Old `CLUBB_bl_init`:

- Reads CLUBB tunable parameters from `../clubb_input/tunable_parameters/tunable_parameters.in`.
- Sets debug level from `config_flags%clubb_debug_level`.
- Calls `setup_grid_api` using heights from the first active column.
- Calls `calc_derrived_params_api`.
- Calls `check_parameters_api`.
- Uses `l_first_call_to_CLUBB_bl_init` so core setup happens once even if WRF calls init for multiple nested domains.
- Initializes/restarts CLUBB state arrays after core setup.

Relevant old references:

- `phys/module_bl_clubb.F:2500` starts `CLUBB_bl_init`.
- `phys/module_bl_clubb.F:3195` validates debug level.
- `phys/module_bl_clubb.F:3202` guards first core setup.
- `phys/module_bl_clubb.F:3264` calls `setup_grid_api`.
- `phys/module_bl_clubb.F:3269` calls `calc_derrived_params_api`.

## CAM Initialization Behavior

CAM:

- Registers persistent state in physics buffers before runtime.
- Allocates PDF and stats structures in `clubb_ini_cam`.
- Sets debug level internally.
- Reads/sets CLUBB tunable parameters.
- Calls grid setup and derived-parameter checks at runtime because grid heights can change.

Useful CAM references:

- `clubb_intr.F90:1450` `clubb_ini_cam`.
- `clubb_intr.F90:3166` runtime `setup_grid_api`.
- `clubb_intr.F90:3179` runtime `calc_derrived_params_api`.

## Recommended WRF Initialization Lifecycle

### Registry generation time

- Add CLUBB package 25.
- Allocate required CLUBB moments and cloud fields only when package 25 is active.
- Mark required persistent moment fields restart-enabled.
- Keep most diagnostic fields history-disabled by default if added.

### `module_physics_init.F`

- Add `USE module_bl_clubb, ONLY: CLUBB_bl_init`.
- Add `CASE (CLUBBSCHEME)`.
- Validate surface layer compatibility. Start permissive with existing surface flux inputs if no hard incompatibility is known.
- Initialize WRF BL tendencies to zero like other schemes.
- Initialize CLUBB state arrays for cold starts.
- On restart, read Registry state and avoid overwriting persistent moments.

### CLUBB global setup

- Read CLUBB tunable parameters once per run.
- Validate `clubb_debug_level`.
- Initialize core configuration and static metadata once.
- Store any global `grid`/metadata state in a way that is OpenMP-safe.
- Fatal early if tunable parameter files are missing or unreadable; do not let
  CLUBB continue with silent defaults unless the chosen core explicitly
  documents safe defaults.

### Per-domain setup

- Confirm vertical dimensions, staggering, and hydrometeor metadata.
- Initialize state arrays for each domain using that domain's dimensions.
- Support nested domains that do not use CLUBB by no-oping cleanly.

### Per-timestep/per-column setup

- Recompute or refresh column heights before `advance_clubb_core_api`.
- Recompute derived grid parameters if heights or resolution differ.
- Convert current WRF state into CLUBB basis.
- Zero unsupported forcings.
- Re-run lightweight sanity checks before and after `advance_clubb_core_api`.

## Cold-Start Initialization Values

For a first compile/smoke implementation, initialize persistent CLUBB moments
conservatively:

- variances (`wp2_sgs`, `rtp2_sgs`, `thlp2_sgs`, `up2_sgs`, `vp2_sgs`) to
  small nonnegative values accepted by CLUBB checks.
- fluxes/covariances (`wpthlp_sgs`, `wprtp_sgs`, `rtpthlp_sgs`, `upwp_sgs`,
  `vpwp_sgs`) to zero unless old WRF initialization provides a better value.
- cloud fields (`rcm_CLUBB`, `cf_CLUBB`) from current `qc_curr` and bounded
  cloud fraction, or zero for dry/no-cloud starts.

Do not invent physically rich initialization until the basic adapter runs.
Restarted runs should read Registry values and skip cold-start overwrites.

## Restart Policy

Required restart fields for v1:

- `wpthlp_sgs`
- `wprtp_sgs`
- `wp2_sgs`
- `wp3_sgs`
- `rtp2_sgs`
- `thlp2_sgs`
- `rtpthlp_sgs`
- `up2_sgs`
- `vp2_sgs`
- `upwp_sgs`
- `vpwp_sgs`
- `rcm_CLUBB`
- `cf_CLUBB`

Potential restart fields pending API tests:

- PDF parameter arrays.
- higher-order PDF/diagnostic moment fields.

If a deferred field is promoted for restart, keep it out of history output by
default. Restart fidelity and user-facing diagnostics are separate concerns.

Restart acceptance test:

- A continuous short run and split restart run should produce close-enough fields for core CLUBB state and WRF means. If PDF fields are not restarted and differences are large immediately after restart, promote PDF fields to restart state.

## Debug/Garbage Detection Settings

Use `clubb_debug_level=2` only for tiny smoke/debug runs because old WRF notes it adds extra checks. Default v1 should be lower for routine tests.

Recommended adapter-level checks independent of CLUBB debug level:

- finite tendencies and state.
- pressure and density positive.
- cloud fraction between `0` and `1`.
- water species not severely negative.
- moment magnitudes below configured sanity thresholds.
- first bad timestep printed with domain, tile, column, level, variable, value.
