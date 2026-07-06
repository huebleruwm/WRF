# 02 Variable Mapping Report

## Purpose

This report maps host-model variables to the CLUBB interface. Old WRF-CLUBB is
the primary WRF-specific reference. CAM is the modern CLUBB host-interface
reference. MYNN is the current WRF-native comparison scheme.

Canonical machine-readable rows are in `02_variable_mapping.csv`.
Old Registry field decisions are also split into
`02_registry_field_classification.csv` for implementation tracking.

## Registry Dimension And IO Notes

Old `Registry/registry.clubb` uses these patterns:

| Registry pattern | Meaning for implementation |
|---|---|
| `ikj` | 3D WRF state on normal mass-like storage order. |
| `ikjf` | 4D family field; old WRF used this for each PDF component group. |
| `ikj{nmc}` | 4D SILHS sample dimension; drop in v1. |
| `ij{lens}` | SILHS random seed dimension; drop in v1. |
| stagger `Z` | Vertically staggered relative to unstaggered mass levels; verify WRF/CLUBB `zm` mapping before adding fields. |
| IO `r` | Restart. Required for persistent CLUBB prognostic moments. |
| IO `h` | History output. Avoid by default for high-volume debug fields. |
| IO `u`/`s`/`d` | Auxiliary/update streams in old WRF. Do not copy blindly; choose current WRF IO flags deliberately. |

Default v1 rule: restart the smallest set needed for continuity, history-output
only low-volume diagnostics, and keep PDF/SILHS-sized fields out of history
unless a specific diagnostic test requires them.

## Core Host-State Mapping

| Physical concept | WRF 4.8 target | Old WRF-CLUBB | CAM reference | CLUBB/API concept | Grid | v1 decision |
|---|---|---|---|---|---|---|
| Horizontal wind u | `u_phy` | `u_phy`, local `um` | `state%u`, `UM` pbuf | `um` inout, `um_ref` input | mass/zt | Required |
| Horizontal wind v | `v_phy` | `v_phy`, local `vm` | `state%v`, `VM` pbuf | `vm` inout, `vm_ref` input | mass/zt | Required |
| Potential temperature | `th_phy` | `th_phy`, local `thlm` after liquid-water conversion | `state%s`/temperature conversion | `thlm` inout, `thlm_ref` input | mass/zt | Required |
| Water vapor | `qv_curr` | converted into `rtm` with cloud water | `state%q`, `RTM` pbuf | `rtm` inout, `rtm_ref` input | mass/zt | Required |
| Cloud water | `qc_curr` when `flag_qc` | `qc_curr`, `rcm_CLUBB` | `state%qcl`, `RCM` pbuf | `rcm`, `rcm_in_layer` outputs | mass/zt | Required if microphysics has qc |
| Pressure | `p_phy`, `psfc` | `p_in_Pa`, `psfc(i,j)` | state pressure arrays | pressure input | mass/zt and surface | Required |
| Exner | `pi_phy` | `exner` | calculated in CAM | exner input | mass/zt | Required |
| Density | `rho` | `rho`, `rho_zm` | calculated in CAM | density input | zt/zm | Required |
| Vertical wind/subsidence | `w`, `w_2`, SCM forcing | `wm_zm`, `wm_zt` | CAM sets forcing/subsidence arrays | `wm_zm`, `wm_zt` | zt/zm | Required, zero/default for non-SCM where appropriate |
| Grid heights | `z_at_w`, `z`, `ph_2`, `phb` | `momentum_heights`, `thermodynamic_heights` | `setup_grid_api` each call | `gr`, `deltaz`, `grid_type` | zt/zm | Required |
| Surface heat flux | `hfx` | `wpthlp_sfc` | surface flux prep in CAM | `wpthlp_sfc` | surface | Required |
| Surface moisture flux | `qfx` | `wprtp_sfc` | surface flux prep in CAM | `wprtp_sfc` | surface | Required |
| Surface stress/friction | `ust`, wind | `upwp_sfc`, `vpwp_sfc` | surface stress prep | `upwp_sfc`, `vpwp_sfc` | surface | Required |
| Coriolis | WRF map factors/location-derived fields | `fcor`, `fcor_y` | CAM dynamics state | `fcor`, `fcor_y` | column | Required |

## CLUBB Prognostic/Restart State

These are the old Registry fields most likely needed in v1. They are passed to
or updated around `advance_clubb_core_api` and should be restarted unless the
new adapter deliberately reinitializes them and accepts spin-up differences.

| Old Registry field | CAM analog | CLUBB concept | v1 decision |
|---|---|---|---|
| `wpthlp_sgs` | `WPTHLP_nadv` | heat/liquid-water potential temperature flux | Required |
| `wprtp_sgs` | `WPRTP_nadv` | total water flux | Required |
| `wp2_sgs` | `WP2_nadv`, `tke` related | vertical velocity variance | Required |
| `wp3_sgs` | `WP3_nadv` | third moment of vertical velocity | Required |
| `rtp2_sgs` | `RTP2_nadv` | total water variance | Required |
| `thlp2_sgs` | `THLP2_nadv` | liquid-water potential temperature variance | Required |
| `rtpthlp_sgs` | `RTPTHLP_nadv` | covariance of total water and theta-l | Required |
| `up2_sgs` | `UP2_nadv` | u variance | Required |
| `vp2_sgs` | `VP2_nadv` | v variance | Required |
| `upwp_sgs` | `UPWP` | u-w covariance | Required |
| `vpwp_sgs` | `VPWP` | v-w covariance | Required |
| `rcm_CLUBB` | `RCM` | mean cloud water | Required |
| `cf_CLUBB` | `CLOUD_FRAC` | cloud fraction | Required diagnostic/state |

## CLUBB Diagnostic Or Optional State

| Old Registry field | CLUBB/API concept | v1 decision | Reason |
|---|---|---|---|
| `wpthvp_sgs` | virtual potential temperature flux | Diagnostic | Useful for PBL diagnostics, not required for tendency application |
| `wp2thvp_sgs` | wp2-theta-v moment | Diagnostic | CLUBB output; not needed to drive WRF v1 |
| `rtpthvp_sgs` | rt-theta-v covariance | Diagnostic | CLUBB output |
| `thlpthvp_sgs` | theta-l/theta-v covariance | Diagnostic | CLUBB output |
| `wprcp_sgs` | cloud water flux | Diagnostic/optional | Useful for diagnostics; not core tendency path |
| `wpthp_sgs` | theta flux diagnostic | Diagnostic | Host output only |
| `cldcov_CLUBB` | radiation cloud cover | Defer | Needed only if radiation handoff is included |
| `rcm_lyr_CLUBB` | radiation layer condensate | Defer | Needed only if radiation handoff is included |
| `thlprcp_CLUBB` | old development covariance | Drop | Test/development field, not package-required |
| `th_rad_CLUBB` | old test-case radiation tendency | Drop | Test-case-specific |
| `ice_supersat_frac_CLUBB` | ice supersaturation fraction | Defer | Keep only if chosen CLUBB core requires it for restart/diagnostics |
| `rc_coef_CLUBB` | precipitation coefficient | Defer | API output; likely diagnostic unless current core requires persistence |
| `wp2rtp_sgs`, `wp2thlp_sgs`, `uprcp_sgs`, `vprcp_sgs`, `wp4_sgs`, `wpup2_sgs`, `wpvp2_sgs`, `wp2up2_sgs`, `wp2vp2_sgs` | higher-order/PDF-related outputs | Defer/API-dependent | Passed in old call but not all included in old package state list; verify current API persistence need |

Implementation note: if the current CLUBB core requires any deferred field as
an `inout` argument and does not tolerate dummy local scratch, promote it to
Registry restart state before the restart test. Do not promote deferred fields
only because old WRF wrote them to history.

## PDF Parameter Registry Fields

Old WRF declares `pdf_params_CLUBB` on thermodynamic levels and
`pdf_params_zm_CLUBB` on momentum levels. CAM also registers PDF-like fields.

Thermodynamic PDF fields:

`w_1`, `w_2`, `varnce_w_1`, `varnce_w_2`, `rt_1`, `rt_2`,
`varnce_rt_1`, `varnce_rt_2`, `thl_1`, `thl_2`, `varnce_thl_1`,
`varnce_thl_2`, `corr_w_rt_1`, `corr_w_rt_2`, `corr_w_thl_1`,
`corr_w_thl_2`, `corr_rt_thl_1`, `corr_rt_thl_2`, `alpha_thl`,
`alpha_rt`, `crt_1`, `crt_2`, `cthl_1`, `cthl_2`, `chi_1`, `chi_2`,
`stdev_chi_1`, `stdev_chi_2`, `stdev_eta_1`, `stdev_eta_2`,
`covar_chi_eta_1`, `covar_chi_eta_2`, `corr_w_chi_1`, `corr_w_chi_2`,
`corr_w_eta_1`, `corr_w_eta_2`, `corr_chi_eta_1`, `corr_chi_eta_2`,
`rsatl_1`, `rsatl_2`, `rc_1`, `rc_2`, `cloud_frac_1`, `cloud_frac_2`,
`mixt_frac`, `ice_supersat_frac_1`, `ice_supersat_frac_2`.

Momentum PDF fields have the same names with `_zm` suffix.

Decision: defer/API-dependent. They are accepted by the old and CAM CLUBB APIs,
but v1 should first determine whether current CLUBB requires them as restart
state or can recompute them. If exact restart continuity is required, keep them
as restart-only fields and suppress history output by default.

## SILHS Registry Fields

Drop from v1:

`th_lh`, `w_lh`, `qv_lh`, `qc_lh`, `qr_lh`, `qi_lh`, `qs_lh`, `qg_lh`,
`qndrop_lh`, `qnr_lh`, `qni_lh`, `qns_lh`, `qng_lh`, `weights_lh`,
`th_lh_mc`, `qv_lh_mc`, `qc_lh_mc`, `qr_lh_mc`, `qi_lh_mc`, `qs_lh_mc`,
`qg_lh_mc`, `qndrop_lh_mc`, `qnr_lh_mc`, `qni_lh_mc`, `qns_lh_mc`,
`qng_lh_mc`, `lh_seed`, `lh_seed_len`.

Reason: these serve SILHS subcolumns and microphysics estimates. They are not
required for a minimal CLUBB PBL option.

## `advance_clubb_core_api` Argument Coverage

The old WRF call at `phys/module_bl_clubb.F:1794` passes the following groups:

| API group | Arguments | v1 handling |
|---|---|---|
| Grid/control | `gr`, `l_implemented`, `dt_clubb`, `momentum_heights(1)`, `DX`, `DY` | Required |
| Rotation | `fcor`, `fcor_y` | Required |
| Scalar dimensions | `hydromet_dim`, `sclr_dim`, `sclr_tol`, `edsclr_dim`, `sclr_idx` | Required; set scalar dims to zero unless WRF scalar support is added |
| Mean forcings | `thlm_forcing`, `rtm_forcing`, `um_forcing`, `vm_forcing`, `sclrm_forcing`, `edsclrm_forcing` | Required arrays; zero/default in v1 except SCM forcing where available |
| Moment forcings | `wprtp_forcing`, `wpthlp_forcing`, `rtp2_forcing`, `thlp2_forcing`, `rtpthlp_forcing` | Required arrays; zero/default v1 |
| Vertical motion | `wm_zm`, `wm_zt` | Required |
| Surface fluxes | `wpthlp_sfc`, `wprtp_sfc`, `upwp_sfc`, `vpwp_sfc`, `wpsclrp_sfc`, `wpedsclrp_sfc`, `upwp_sfc_pert`, `vpwp_sfc_pert` | Required; scalar/perturbation arrays zero unless enabled |
| Reference state | `rtm_ref`, `thlm_ref`, `um_ref`, `vm_ref`, `ug`, `vg` | Required |
| Pressure/density | `psfc`, `p_in_Pa`, `rho_zm`, `rho`, `exner`, `rho_ds_zm`, `rho_ds_zt`, `invrs_rho_ds_zm`, `invrs_rho_ds_zt`, `thv_ds_zm`, `thv_ds_zt` | Required |
| Hydrometeor metadata | `hm_metadata%l_mix_rat_hm`, `rfrzm`, `wphydrometp`, `wp2hmp`, `rtphmp_zt`, `thlphmp_zt` | Required by API; v1 can use minimal hydromet metadata with qc and zero tendencies for others |
| Parameters/config | `clubb_params`, `nu_vert_res_dep`, `lmin`, `mixt_frac_max_mag`, `theta0`, `ts_nudge`, `rtm_min`, `rtm_nudge_max_altitude`, `clubb_config_flags`, `stats` | Required; stats object should be non-output/minimal |
| Mean state inout | `um`, `vm`, `thlm`, `rtm` | Required; used to compute WRF tendencies |
| Momentum moments | `upwp`, `vpwp`, `up2`, `vp2`, `up3`, `vp3` | Required/defer `up3/vp3` if dummy allowed |
| Thermodynamic moments | `wprtp`, `wpthlp`, `wp2`, `wp3`, `rtp2`, `rtp3_dummy`, `thlp2`, `thlp3_dummy`, `rtpthlp` | Required; dummy third moments if accepted |
| Passive scalar state | `sclrm`, `sclrp2`, `sclrp3`, `sclrprtp`, `sclrpthlp`, `wpsclrp`, `edsclrm`, `sclrpthvp` | Set dimensions to zero in v1 unless scalar mixing is implemented |
| Error state | `err_info` | Required |
| Cloud outputs | `rcm`, `cloud_frac`, `rcm_in_layer`, `cloud_cover` | Required/optional radiation handoff |
| Diagnostic moments | `wpthvp`, `wp2thvp`, `wp2up`, `rtpthvp`, `thlpthvp`, `wp2rtp`, `wp2thlp`, `uprcp`, `vprcp`, `rc_coef_zm`, `wp4`, `wpup2`, `wpvp2`, `wp2up2`, `wp2vp2`, `ice_supersat_frac` | Keep as scratch or diagnostics; decide restart need with current core |
| Perturbation outputs | `um_pert`, `vm_pert`, `upwp_pert`, `vpwp_pert` | Defer/diagnostic |
| PDF outputs | `pdf_params`, `pdf_params_zm`, `pdf_implicit_coefs_terms` | Defer/API-dependent |
| Diffusivity outputs | `Kh_zm`, `Kh_zt`, `invrs_tau_zm`, `Lscale` | Required if WRF diagnostics or scalar mixing use exchange coefficients; otherwise diagnostic |
| Cloud/precip diagnostics | `thlprcp`, `wprcp`, `w_up_in_cloud`, `w_down_in_cloud`, `cloudy_updraft_frac`, `cloudy_downdraft_frac` | Diagnostic/defer |

## MYNN Analog Mapping

MYNN should be used as WRF integration guidance, not as CLUBB internals:

- Registry package `mynnpblscheme` allocates `qke`, `sh3d`, `sm3d`, `tsq`, `qsq`, `cov`, `cldfra_bl`, `qc_bl`, `qi_bl`, `el_pbl`, `tke_pbl`.
- `module_pbl_driver.F` checks required optional arguments before calling `mynnedmf_driver`.
- MYNN returns WRF tendencies directly: `RUBLTEN`, `RVBLTEN`, `RTHBLTEN`, `RQVBLTEN`, `RQCBLTEN`, `RQIBLTEN`, number concentration tendencies, plus `EXCH_H`, `EXCH_M`, `PBLH`, `KPBL`.
- `run/README.namelist` documents MYNN cloud, EDMF, scalar, aerosol, and output flags.

For CLUBB v1, mirror MYNN's WRF integration style: Registry-gated state,
present-argument checks in the PBL driver, direct WRF BL tendencies, exchange
coefficient diagnostics if available, and namelist-level selection.

## Conversion Details To Verify During Implementation

- `theta-l` basis: old WRF converts from WRF potential temperature plus cloud
  condensate into CLUBB `thlm`, then adds the latent heating term back when
  computing `RTHBLTEN`.
- Total water basis: old WRF forms `rtm` from vapor plus condensate, then
  computes `RQVBLTEN` by subtracting the cloud-water tendency.
- Surface flux units: WRF `hfx` is W m-2 and must be divided by density, heat
  capacity, and Exner-related factors as appropriate for the CLUBB flux basis;
  WRF `qfx` is converted to kinematic moisture flux with density.
- Staggering: `wp2`, `wpthlp`, `wprtp`, `upwp`, and `vpwp` live naturally on
  CLUBB momentum/interface levels, while means such as `um`, `vm`, `thlm`, and
  `rtm` live on thermodynamic/mass levels.
- Bounds: ensure `rcm_CLUBB >= 0`, `cf_CLUBB in [0,1]`, and variances remain
  nonnegative after conversion, before WRF tendencies are accepted.
