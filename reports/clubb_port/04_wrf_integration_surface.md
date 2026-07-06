# 04 WRF Integration Surface And Call Order Report

## Existing Selector Pattern

WRF selects PBL schemes through `bl_pbl_physics`:

- `Registry/Registry.EM_COMMON:2489` declares the namelist option.
- `Registry/Registry.EM_COMMON:3227-3241` declares PBL packages.
- MYNN is `mynnpblscheme bl_pbl_physics==5`.
- CAMUWPBL is `camuwpblscheme bl_pbl_physics==9`.

Recommended CLUBB selector:

- Add `clubbscheme bl_pbl_physics==25`.
- Use `bl_pbl_physics=5` for MYNN baseline runs.
- Use `bl_pbl_physics=25` for CLUBB runs.
- Do not add a separate MYNN-vs-CLUBB flag.

## Current WRF Call Order

High-level flow:

1. Registry generates state, package, namelist, and `module_state_description` symbols.
2. `module_physics_init.F` validates scheme compatibility and initializes scheme state.
3. `dyn_em/module_first_rk_step_part1.F` calls physics drivers, including PBL driver, passing package-allocated arrays.
4. `phys/module_pbl_driver.F` dispatches to the selected PBL scheme.
5. PBL scheme returns `R*BLTEN` tendencies and diagnostics such as exchange coefficients and PBL height.
6. `phys/module_physics_addtendc.F` adds BL tendencies to model tendency arrays.
7. WRF restart/history IO uses Registry metadata.

Current line-level anchors:

- `dyn_em/module_first_rk_step_part1.F:1164` contains the primary `CALL pbl_driver`.
- `phys/module_pbl_driver.F:1663` starts the MYNN branch.
- `phys/module_pbl_driver.F:1972` starts the CAMUWPBL branch.
- `phys/module_physics_addtendc.F:704` starts the MYNN BL tendency-add branch.
- `phys/module_physics_addtendc.F:903` starts the CAMUWPBL tendency-add branch.

Implementation implication: CLUBB package fields must be threaded into the
single current PBL driver call site and the selected tendency-add case.

## Required WRF Touch Points

| Surface | Responsibility for CLUBB |
|---|---|
| `Registry/Registry.EM_COMMON` plus optional `Registry/registry.clubb` include | Add package 25, state fields, rconfig options, restart/history metadata |
| `phys/module_physics_init.F` | Import `CLUBB_bl_init`; add `CASE (CLUBBSCHEME)`; initialize tendencies and CLUBB moments |
| `phys/module_pbl_driver.F` | Import `CLUBBSCHEME` and `module_bl_clubb`; add optional args/state fields; add `CASE (CLUBBSCHEME)` |
| `dyn_em/module_first_rk_step_part1.F` | Pass CLUBB Registry arrays into PBL driver call sites |
| `dyn_em/module_first_rk_step_part2.F` | Verify tendency addition and any BL-dependent follow-up logic |
| `phys/module_physics_addtendc.F` | Add or verify `CASE (CLUBBSCHEME)` handling follows normal BL tendency path |
| `phys/module_radiation_driver.F` | Defer optional cloud cover/rcm layer coupling |
| `phys/CMakeLists.txt` | Add CLUBB adapter/core sources |
| `phys/Makefile` and dependency files | Add legacy build entries if legacy compile remains supported |

## MYNN As Integration Reference

MYNN is useful because it already performs many WRF duties a CLUBB PBL must
perform:

- Registry package allocates PBL state and scalars:
  - `qke`, `sh3d`, `sm3d`, `tsq`, `qsq`, `cov`
  - `cldfra_bl`, `qc_bl`, `qi_bl`
  - `el_pbl`, `tke_pbl`
- `module_physics_init.F:4029` validates compatible surface layer schemes and calls `mynnedmf_init`.
- `module_pbl_driver.F:1663` checks that required optional arguments are present before calling `mynnedmf_driver`.
- MYNN returns the same main BL tendency family CLUBB should return:
  - `RUBLTEN`, `RVBLTEN`, `RTHBLTEN`, `RQVBLTEN`, `RQCBLTEN`, `RQIBLTEN`
- MYNN also returns diagnostics/secondary outputs:
  - `EXCH_H`, `EXCH_M`, `PBLH`, `KPBL`, cloud fraction/cloud water, EDMF arrays.
- `run/README.namelist:774-821` documents MYNN budget, cloud, EDMF, scalar, aerosol, and output options.

The actual `phys/MYNN-EDMF` source submodule is uninitialized in this checkout,
so deeper algorithmic inspection requires initializing that submodule. This is
not a blocker for planning CLUBB wiring because the current WRF driver and
Registry already reveal MYNN's host-model contract.

## CLUBB Package Allocation Proposal

Use one package for v1:

```text
package clubbscheme bl_pbl_physics==25 - state:wpthlp_sgs,wprtp_sgs,wp2_sgs,wp3_sgs,rtp2_sgs,thlp2_sgs,rtpthlp_sgs,upwp_sgs,vpwp_sgs,up2_sgs,vp2_sgs,rcm_CLUBB,cf_CLUBB
```

Add optional diagnostics only after compile/smoke:

```text
wpthvp_sgs,wp2thvp_sgs,rtpthvp_sgs,thlpthvp_sgs,wprcp_sgs,wpthp_sgs
```

Defer radiation fields:

```text
cldcov_CLUBB,rcm_lyr_CLUBB
```

Defer PDF fields unless current CLUBB API/restart tests require them:

```text
pdf_params_CLUBB:...
pdf_params_zm_CLUBB:...
```

## Tendency Path

CLUBB should follow the normal PBL tendency path:

- Return BL tendencies in `RUBLTEN`, `RVBLTEN`, `RTHBLTEN`, `RQVBLTEN`, `RQCBLTEN`.
- Add a `CASE (CLUBBSCHEME)` in `module_physics_addtendc.F` by copying the
  MYNN/CAMUWPBL pattern unless a later source inspection proves package 25 is
  already covered.
- Add `RTHBLTEN`, `RUBLTEN`, `RVBLTEN`, `RQVBLTEN`, and `RQCBLTEN` to the
  model tendency arrays. Add `RQIBLTEN` only if the v1 adapter returns an ice
  tendency; otherwise return zero and keep the standard call shape.

Old WRF-CLUBB computed tendencies by differencing updated means:

- `RTHBLTEN = (thlm_new - thlm_old) / dt + latent_heat_term`
- `RQVBLTEN = (rtm_new - rtm_old) / dt - RQCBLTEN`
- `RQCBLTEN = (rcm_or_rcm_layer - qc_curr) / dt`
- `RUBLTEN = (um_new - um_old) / dt`
- `RVBLTEN = (vm_new - vm_old) / dt`

This is also consistent with CAM's host tendency pattern.

Important MYNN detail: the MYNN tendency-add case does not add `RQCBLTEN` to
`moist_tendf(P_QC)` when `adv_moist_cond` is true in the shown branch; it uses
the WRF conditional moisture/scalar path. CLUBB should copy an existing branch
with the same desired water-species behavior and then be checked with a small
qc-enabled microphysics run.

## Call-Site Risks

- WRF 4.8 PBL driver signature is much larger than old WRF's; do not textually merge the old argument list.
- Optional arguments must be present-gated like MYNN to avoid runtime fatal errors with missing package fields.
- Nested domains can use different physics; CLUBB init must be per-domain safe while core allocation remains globally safe.
- Registry fields must use correct staggering and restart IO, or restart tests will fail.
- Radiation and microphysics coupling must be staged after the basic BL tendency path works.
