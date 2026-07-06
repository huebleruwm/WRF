# 07 Cheap Test And Garbage Detection Report

## Test Strategy

Start with tests that isolate integration failures before judging science.
Use MYNN as the WRF-native baseline and CLUBB as a namelist-level alternative:

- MYNN baseline: `bl_pbl_physics = 5`.
- CLUBB candidate: `bl_pbl_physics = 25`.

Do not expect bitwise or close physics agreement between MYNN and CLUBB. Use
MYNN to prove WRF setup, call order, tendency plumbing, and gross sanity.

## Candidate Test Ranking

| Rank | Case | Why | Cost | Caveats | Recommended use |
|---:|---|---|---|---|---|
| 1 | `test/em_scm_xy` | 3x3 SCM stencil, already uses PBL/radiation/microphysics, has `force_ideal.nc` in old and current-style setup | Very cheap | Requires forcing file setup and SCM-specific inputs | First physics-relevant smoke if files are present |
| 2 | `test/em_seabreeze2d_x` | Idealized with surface/PBL coupling; current namelist uses PBL option 1 and windfarm variant uses MYNN 5 | Cheap/moderate | More physics than SCM; sea breeze may be sensitive | First MYNN-vs-CLUBB comparison |
| 3 | `test/em_quarter_ss` | Very cheap idealized case; old WRF has CLUBB-specific quarter_ss namelists | Very cheap | Current default has `bl_pbl_physics=0`; enabling PBL may not be physically meaningful without setup edits | Compile/smoke and restart mechanics |
| 4 | `test/em_les` | LES reference, cloud/turbulence-relevant | More expensive | PBL off by design; not a direct PBL comparison | Later qualitative reference, not first smoke |

Current checkout preflight:

- `test/em_scm_xy/force_ideal.nc` is present.
- `test/em_scm_xy` has `input_sounding`, `input_soil`, `GABLS_II_forcing.txt`, and `namelist.input`.
- `test/em_quarter_ss` has only standard current namelists; the old WRF tree has extra CLUBB-specific quarter-ss namelists that can be mined later.
- `test/em_seabreeze2d_x` has a normal namelist and a `namelist.input.windfarm` variant that already uses MYNN.
- `test/em_les` has local soundings and namelists, but its default setup is LES with PBL off.

## Initial Test Matrix

| Test | Namelist baseline | CLUBB edit | Pass criteria |
|---|---|---|---|
| Build-only | no runtime | none | `ideal.exe` and `wrf.exe` link |
| SCM MYNN smoke | `test/em_scm_xy`, set `bl_pbl_physics=5` | none | MYNN run completes short duration |
| SCM CLUBB smoke | same as MYNN smoke | `bl_pbl_physics=25` | CLUBB init/call/tendency path completes |
| Seabreeze MYNN baseline | `test/em_seabreeze2d_x`, set `bl_pbl_physics=5` | none | finite fields and plausible PBL evolution |
| Seabreeze CLUBB comparison | same as MYNN baseline | `bl_pbl_physics=25` | finite fields; gross profiles not exploding |
| Quarter_ss mechanics | `test/em_quarter_ss`, shortened runtime | `bl_pbl_physics=25` | cheap restart and MPI decomposition checks |
| Restart check | best passing cheap case | split run with restart | continuous and restart-split runs agree within chosen tolerance |

## Garbage Detection

Add temporary or permanent debug checks near the CLUBB adapter boundary. Record
domain, tile, `i`, `j`, `k`, variable, value, and timestep for the first
failure.

Immediate fatal checks:

- NaN or Inf in input state, CLUBB state, or returned tendencies.
- `p_phy <= 0`, `psfc <= 0`, or `rho <= 0`.
- cloud fraction outside `[0,1]` by more than small tolerance.
- water species below a configured severe-negative threshold.
- `wp2`, `rtp2`, `thlp2`, `up2`, `vp2` strongly negative.
- huge absolute tendencies, using conservative first thresholds:
  - theta tendency larger than `0.1 K s-1`.
  - water tendency larger than `1e-3 kg kg-1 s-1`.
  - wind tendency larger than `1 m s-2`.

Soft diagnostics:

- min/max/mean profiles for theta, qv, qc, u, v.
- min/max profiles for CLUBB moments.
- surface fluxes after unit conversion.
- PBL height if available.
- `RTHBLTEN`, `RQVBLTEN`, `RQCBLTEN`, `RUBLTEN`, `RVBLTEN`.
- cloud fraction and `rcm_CLUBB`.

Minimum text summary per run:

```text
case, scheme, timestep, status
min/max theta, qv, qc, u, v
min/max RTHBLTEN, RQVBLTEN, RQCBLTEN, RUBLTEN, RVBLTEN
min/max wp2_sgs, wp3_sgs, wpthlp_sgs, wprtp_sgs
min/max rcm_CLUBB, cf_CLUBB
first_bad_variable, first_bad_i, first_bad_j, first_bad_k, first_bad_value
```

This can be generated from `wrfout` files after a run, or printed directly by
the adapter while the implementation is unstable.

## Comparison Outputs

For each MYNN/CLUBB paired run, compare:

- run completion status and first bad timestep.
- domain-wide min/max time series.
- vertical profiles at one or more central columns.
- integrated column water and heat tendency sanity.
- PBL height or proxy turbulent-layer depth.
- cloud fraction and cloud water profiles.

Use simple NetCDF postprocessing after WRF output exists. Do not require a full
plotting framework for v1; text summaries are enough to catch garbage.

## Restart And Parallel Tests

Restart:

- Run one short continuous case.
- Run the same case split at midpoint with restart.
- Compare WRF means and CLUBB state fields at final time.
- If missing PDF restart fields cause immediate divergence, promote the PDF
fields to restart state.

Parallel:

- Run the cheapest passing case with one MPI rank and multiple MPI ranks.
- Compare gross min/max and output reproducibility.
- Run OpenMP only after old threadprivate/global CLUBB state has been reviewed.

Suggested first durations:

- smoke: 3-10 model timesteps, enough to enter PBL more than once.
- debug: 30-60 model minutes for SCM/seabreeze after smoke is stable.
- restart: split a short run at the midpoint, not a long science run.

These durations should be shortened further if `clubb_debug_level=2` is used.

## Test Acceptance

Minimum before moving beyond research/compile stage:

1. Build-only success.
2. One cheap MYNN baseline run succeeds.
3. One matching CLUBB smoke run reaches at least several PBL calls.
4. CLUBB smoke run has no NaNs/Infs and no severe state violations.
5. One restart split test identifies whether current Registry state is sufficient.
