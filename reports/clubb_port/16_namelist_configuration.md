# CLUBB Namelist Configuration Checkpoint

## What Was Implemented

WRF now exposes the CLUBB v1 configuration surface as normal scalar
`&physics` namelist entries generated from `Registry/Registry.EM_COMMON`.
This replaces the earlier file-path approach.

The Registry now has a dedicated CLUBB section with:

- `clubb_debug_level`
- CLUBB configurable model flags as individual `clubb_*` logical/integer
  entries, for example `clubb_l_predict_upwp_vpwp` and
  `clubb_l_smooth_heaviside_tau_wpxp`
- CLUBB tunable parameters as individual `clubb_*` real entries, for example
  `clubb_c1`, `clubb_c_wp3_pr_turb`, and `clubb_c_wp2_splat`

The old WRF-side controls
`clubb_tunable_parameters_file` and `clubb_configurable_model_flags_file`
were removed. CLUBB parameters and flags are now filled from
`model_config_rec%clubb_*` during the lazy CLUBB initialization on the first
PBL call.

Defaults are encoded in the Registry entries. They are intended to match the
previous checked-in CLUBB default file behavior, while also preserving core
defaults for parameters that were omitted from the old default files.

## How To Change Values

Set entries directly in the WRF `&physics` namelist:

```fortran
&physics
  bl_pbl_physics = 25,
  clubb_debug_level = 1,
  clubb_l_predict_upwp_vpwp = .false.,
  clubb_l_smooth_heaviside_tau_wpxp = .true.,
  clubb_c_wp3_pr_turb = 0.75,
  clubb_c_wp2_splat = 0.10,
/
```

For scripts that use WRF's generated namelist helper, the generated shell
environment variables follow WRF convention, for example:

```bash
NL_CLUBB_DEBUG_LEVEL=1
NL_CLUBB_L_SMOOTH_HEAVISIDE_TAU_WPXP=.false.
NL_CLUBB_C_WP3_PR_TURB=0.75
```

The v1 entries are scalar rather than `max_domains` arrays because the current
CLUBB adapter still has module-global initialization/state assumptions.
Per-domain parameter sets should wait until CLUBB initialization and stored
state are made explicitly per-domain.

## Files Touched

- `Registry/Registry.EM_COMMON`: added a CLUBB namelist section with the debug
  level, configurable model flags, and tunable parameters.
- `phys/clubb/WRF/module_bl_clubb.F90`: reads `model_config_rec%clubb_*`,
  initializes `clubb_params`, initializes `clubb_config_flags_type`, and sets
  the CLUBB debug level.
- `phys/module_pbl_driver.F`: removed file-path arguments from the CLUBB call
  path.
- `dyn_em/module_first_rk_step_part1.F`: removed file-path pass-through from
  RK timestep PBL driver calls.
- `run_mynn_squall2d_cloud_script.sh`: stopped stamping CLUBB parameter/flag
  filenames into generated namelists; individual `clubb_*` entries can now be
  added as normal WRF `&physics` fields.

## Confirmation Run

Command:

```bash
RUN_MINUTES=20 MIN_HISTORY_TIMES=20 HISTORY_INTERVAL=1 JOBS=4 \
  PBL_SCHEME=25 LABEL=clubb_registry_config CLUBB_DEBUG_LEVEL=1 \
  ./run_mynn_squall2d_cloud_script.sh
```

Result: build, ideal initialization, WRF run, and output validation passed.

Generated run directory:

```text
install_squall2d_cloud_gnu13_cpp/test/em_squall2d_x_clubb_registry_config_cloud
```

Generated `namelist.input` contains only the explicit test override:

```text
clubb_debug_level = 1,
bl_pbl_physics = 25,
```

The other CLUBB flags and parameters came from Registry defaults.

`wrf.log` confirms runtime consumption:

```text
CLUBB: debug level = 1
CLUBB: initializing configurable model flags from WRF namelist entries
CLUBB: initializing tunable parameters from WRF namelist entries
```

Generated Registry artifacts confirm representative fields are present in WRF's
namelist plumbing:

- `inc/namelist_statements.inc`: `clubb_debug_level`,
  `clubb_l_smooth_heaviside_tau_wpxp`, `clubb_c_wp3_pr_turb`,
  `clubb_c_wp2_splat`
- `inc/namelist_defaults.inc`: default values for the same fields
- `inc/nl_config.inc`: `nl_get_*` and `nl_set_*` accessors for the same fields
- `inc/state_struct.inc` and `inc/config_assigns.inc`: storage and
  config-record assignment for the same fields

The output validator reported nonzero CLUBB fields including `wpthlp_sgs`,
`wprtp_sgs`, `wp2_sgs`, `wp3_sgs`, `upwp_sgs`, `up2_sgs`, `vp2_sgs`,
`rcm_CLUBB`, and `cf_CLUBB`.

## Remaining Notes

- `configurable_silhs_flags_nl` remains intentionally excluded for v1.
- CLUBBSTATS/SILHS file-driven controls remain intentionally excluded for v1.
- A future per-domain CLUBB configuration should revisit scalar Registry
  entries once CLUBB state and initialization are no longer module-global.
