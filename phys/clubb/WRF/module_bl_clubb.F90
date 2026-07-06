module module_bl_clubb

  ! V1 integration notes:
  ! - CLUBB core setup is module-global and currently assumes one active WRF
  !   domain/tile shape. Nested domains or changing tile widths need per-domain
  !   CLUBB state before they should be considered supported.
  ! - Coriolis, geostrophic wind, and reference/nudging profiles are zeroed in
  !   this minimal adapter. That is adequate for idealized smoke tests, but it
  !   is not a complete real-case momentum forcing interface.

  use module_model_constants, only: cp, g, xlv
  use module_wrf_error
  use module_configure, only: model_config_rec

  use clubb_api_module, only: &
       advance_clubb_core_api, check_clubb_settings_api, check_parameters_api, &
       setup_grid_api, setup_grid_heights_api, calc_derrived_params_api,       &
       set_clubb_debug_level_api,                                           &
       init_default_err_info_api, cleanup_err_info_api,                       &
       init_pdf_params_api, init_pdf_implicit_coefs_terms_api,                &
       initialize_clubb_config_flags_type_api, print_clubb_config_flags_api,  &
       zt2zm_api

  use clubb_api_module, only: &
       clubb_config_flags_type, err_info_type, grid, implicit_coefs_terms,     &
       nu_vertical_res_dep, pdf_parameter, sclr_idx_type, stats_type

  use clubb_api_module, only: &
       clubb_fatal_error, core_rknd, em_min, rt_tol, thl_tol,                 &
       w_tol_sqd

  use parameter_indices, only: &
       nparams, iC1, iC1b, iC1c, &
       iC2rt, iC2thl, iC2rtthl, iC4, &
       iC_uu_shr, iC_uu_buoy, iC6rt, iC6rtb, &
       iC6rtc, iC6thl, iC6thlb, iC6thlc, &
       iC7, iC7b, iC7c, iC8, &
       iC8b, iC10, iC11, iC11b, &
       iC11c, iC12, iC13, iC14, &
       iC_wp2_pr_dfsn, iC_wp3_pr_tp, iC_wp3_pr_turb, iC_wp3_pr_dfsn, &
       iC_wp2_splat, iC6rt_Lscale0, iC6thl_Lscale0, iC7_Lscale0, &
       iwpxp_L_thresh, ic_K, ic_K1, inu1, &
       ic_K2, inu2, ic_K6, inu6, &
       ic_K8, inu8, ic_K9, inu9, &
       inu10, ic_K_hm, ic_K_hmb, iK_hm_min_coef, &
       inu_hm, islope_coef_spread_DG_means_w, ipdf_component_stdev_factor_w, icoef_spread_DG_means_rt, &
       icoef_spread_DG_means_thl, igamma_coef, igamma_coefb, igamma_coefc, &
       imu, ibeta, ilmin_coef, iomicron, &
       izeta_vrnce_rat, iupsilon_precip_frac_rat, ilambda0_stability_coef, imult_coef, &
       itaumin, itaumax, iLscale_mu_coef, iLscale_pert_coef, &
       ialpha_corr, iSkw_denom_coef, ic_K10, ic_K10h, &
       ithlp2_rad_coef, ithlp2_rad_cloud_frac_thresh, iup2_sfc_coef, iSkw_max_mag, &
       iC_invrs_tau_bkgnd, iC_invrs_tau_sfc, iC_invrs_tau_shear, iC_invrs_tau_N2, &
       iC_invrs_tau_N2_wp2, iC_invrs_tau_N2_xp2, iC_invrs_tau_N2_wpxp, iC_invrs_tau_N2_clear_wp3, &
       iC_invrs_tau_wpxp_Ri, iC_invrs_tau_wpxp_N2_thresh, ixp3_coef_base, ixp3_coef_slope, &
       ialtitude_threshold, irtp2_clip_coef, iCx_min, iCx_max, &
       iRichardson_num_min, iRichardson_num_max, ia3_coef_min, ia_const, &
       ibv_efold, iwpxp_Ri_exp, iz_displace

  implicit none

  private
  public :: CLUBB_bl_init
  public :: CLUBB_bl_scheme

  logical, parameter :: l_implemented = .true.
  logical, parameter :: l_ascending_grid = .true.
  integer, parameter :: grid_type = 3
  integer, parameter :: hydromet_dim = 1
  integer, parameter :: sclr_dim = 0
  integer, parameter :: edsclr_dim = 0

  real(kind=core_rknd), parameter :: deltaz = 10.0_core_rknd
  real(kind=core_rknd), parameter :: zm_init = 0.0_core_rknd
  real(kind=core_rknd), parameter :: zm_top = 0.0_core_rknd
  real(kind=core_rknd), parameter :: rtm_min = epsilon(1.0_core_rknd)
  real(kind=core_rknd), parameter :: rtm_nudge_max_altitude = 10000.0_core_rknd
  real(kind=core_rknd), parameter :: theta0 = 300.0_core_rknd
  real(kind=core_rknd), parameter :: ts_nudge = 86400.0_core_rknd
  real(kind=core_rknd), parameter :: eps_wind = 1.0e-6_core_rknd
  real(kind=core_rknd), parameter :: eps_rho = 1.0e-6_core_rknd
  real(kind=core_rknd), parameter :: eps_height = 1.0e-3_core_rknd
  real(kind=core_rknd), parameter :: eps_exner = 1.0e-6_core_rknd

  logical :: clubb_core_ready = .false.
  integer :: clubb_nzm = -1
  integer :: clubb_nzt = -1
  integer :: clubb_ncol = -1

  type(grid) :: gr
  type(clubb_config_flags_type) :: clubb_config_flags
  type(nu_vertical_res_dep) :: nu_vert_res_dep
  type(pdf_parameter) :: pdf_params
  type(pdf_parameter) :: pdf_params_zm
  type(implicit_coefs_terms) :: pdf_implicit_coefs_terms
  type(sclr_idx_type) :: sclr_idx

  real(kind=core_rknd), allocatable, dimension(:,:) :: clubb_params
  real(kind=core_rknd) :: lmin = 0.0_core_rknd
  real(kind=core_rknd) :: mixt_frac_max_mag = 0.0_core_rknd

contains

  subroutine CLUBB_bl_init()

    implicit none

    ! Initialization is intentionally lazy: the PBL driver owns the first
    ! complete set of WRF column heights needed by CLUBB's grid setup.

  end subroutine CLUBB_bl_init

  subroutine CLUBB_bl_scheme(                                                 &
       dtbl, dx, dy, ht, xland, ust, hfx, qfx,                                &
       u_phy, v_phy, w, th_phy, rho, p_phy, pi_phy, p8w, t_phy, z, z_at_w,    &
       qv_curr, qc_curr,                                                      &
       wpthlp_sgs, wprtp_sgs, wp2_sgs, wp3_sgs, rtp2_sgs, thlp2_sgs,          &
       rtpthlp_sgs, upwp_sgs, vpwp_sgs, up2_sgs, vp2_sgs, rcm_CLUBB,          &
       cf_CLUBB, cldfra, rublten, rvblten, rthblten, rqvblten, rqcblten, pblh, &
       ids, ide, jds, jde, kds, kde,                                          &
       ims, ime, jms, jme, kms, kme,                                          &
       its, ite, jts, jte, kts, kte                                           )

    implicit none

    integer, intent(in) :: ids, ide, jds, jde, kds, kde
    integer, intent(in) :: ims, ime, jms, jme, kms, kme
    integer, intent(in) :: its, ite, jts, jte, kts, kte

    real, intent(in) :: dtbl
    real, intent(in) :: dx
    real, intent(in) :: dy
    real, dimension(ims:ime,jms:jme), intent(in) :: ht
    real, dimension(ims:ime,jms:jme), intent(in) :: xland
    real, dimension(ims:ime,jms:jme), intent(in) :: ust
    real, dimension(ims:ime,jms:jme), intent(in) :: hfx
    real, dimension(ims:ime,jms:jme), intent(in) :: qfx

    real, dimension(ims:ime,kms:kme,jms:jme), intent(in) :: u_phy
    real, dimension(ims:ime,kms:kme,jms:jme), intent(in) :: v_phy
    real, dimension(ims:ime,kms:kme,jms:jme), intent(in) :: w
    real, dimension(ims:ime,kms:kme,jms:jme), intent(in) :: th_phy
    real, dimension(ims:ime,kms:kme,jms:jme), intent(in) :: rho
    real, dimension(ims:ime,kms:kme,jms:jme), intent(in) :: p_phy
    real, dimension(ims:ime,kms:kme,jms:jme), intent(in) :: pi_phy
    real, dimension(ims:ime,kms:kme,jms:jme), intent(in) :: p8w
    real, dimension(ims:ime,kms:kme,jms:jme), intent(in) :: t_phy
    real, dimension(ims:ime,kms:kme,jms:jme), intent(in) :: z
    real, dimension(ims:ime,kms:kme,jms:jme), intent(in) :: z_at_w
    real, dimension(ims:ime,kms:kme,jms:jme), intent(in) :: qv_curr
    real, dimension(ims:ime,kms:kme,jms:jme), intent(in) :: qc_curr

    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: wpthlp_sgs
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: wprtp_sgs
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: wp2_sgs
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: wp3_sgs
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: rtp2_sgs
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: thlp2_sgs
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: rtpthlp_sgs
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: upwp_sgs
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: vpwp_sgs
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: up2_sgs
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: vp2_sgs
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: rcm_CLUBB
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: cf_CLUBB
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: cldfra
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: rublten
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: rvblten
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: rthblten
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: rqvblten
    real, dimension(ims:ime,kms:kme,jms:jme), intent(inout) :: rqcblten
    real, dimension(ims:ime,jms:jme), intent(inout) :: pblh

    integer :: i, j, k, kk, km, ic
    integer :: i_end, j_end
    integer :: nzt, nzm, ncol

    real(kind=core_rknd), allocatable, dimension(:,:) :: thlm
    real(kind=core_rknd), allocatable, dimension(:,:) :: rtm
    real(kind=core_rknd), allocatable, dimension(:,:) :: um
    real(kind=core_rknd), allocatable, dimension(:,:) :: vm
    real(kind=core_rknd), allocatable, dimension(:,:) :: thlm_old
    real(kind=core_rknd), allocatable, dimension(:,:) :: rtm_old
    real(kind=core_rknd), allocatable, dimension(:,:) :: um_old
    real(kind=core_rknd), allocatable, dimension(:,:) :: vm_old
    real(kind=core_rknd), allocatable, dimension(:,:) :: thlm_forcing
    real(kind=core_rknd), allocatable, dimension(:,:) :: rtm_forcing
    real(kind=core_rknd), allocatable, dimension(:,:) :: um_forcing
    real(kind=core_rknd), allocatable, dimension(:,:) :: vm_forcing
    real(kind=core_rknd), allocatable, dimension(:,:) :: wm_zt
    real(kind=core_rknd), allocatable, dimension(:,:) :: rho_zt
    real(kind=core_rknd), allocatable, dimension(:,:) :: rho_ds_zt
    real(kind=core_rknd), allocatable, dimension(:,:) :: invrs_rho_ds_zt
    real(kind=core_rknd), allocatable, dimension(:,:) :: thv_ds_zt
    real(kind=core_rknd), allocatable, dimension(:,:) :: rfrzm
    real(kind=core_rknd), allocatable, dimension(:,:) :: p_in_Pa
    real(kind=core_rknd), allocatable, dimension(:,:) :: exner
    real(kind=core_rknd), allocatable, dimension(:,:) :: rcm
    real(kind=core_rknd), allocatable, dimension(:,:) :: cloud_frac
    real(kind=core_rknd), allocatable, dimension(:,:) :: wp3
    real(kind=core_rknd), allocatable, dimension(:,:) :: up3
    real(kind=core_rknd), allocatable, dimension(:,:) :: vp3
    real(kind=core_rknd), allocatable, dimension(:,:) :: rtp3
    real(kind=core_rknd), allocatable, dimension(:,:) :: thlp3
    real(kind=core_rknd), allocatable, dimension(:,:) :: wp2thvp
    real(kind=core_rknd), allocatable, dimension(:,:) :: wp2up
    real(kind=core_rknd), allocatable, dimension(:,:) :: wp2rtp
    real(kind=core_rknd), allocatable, dimension(:,:) :: wp2thlp
    real(kind=core_rknd), allocatable, dimension(:,:) :: wpup2
    real(kind=core_rknd), allocatable, dimension(:,:) :: wpvp2
    real(kind=core_rknd), allocatable, dimension(:,:) :: ice_supersat_frac
    real(kind=core_rknd), allocatable, dimension(:,:) :: um_pert
    real(kind=core_rknd), allocatable, dimension(:,:) :: vm_pert
    real(kind=core_rknd), allocatable, dimension(:,:) :: Kh_zt
    real(kind=core_rknd), allocatable, dimension(:,:) :: rcm_in_layer
    real(kind=core_rknd), allocatable, dimension(:,:) :: cloud_cover
    real(kind=core_rknd), allocatable, dimension(:,:) :: w_up_in_cloud
    real(kind=core_rknd), allocatable, dimension(:,:) :: w_down_in_cloud
    real(kind=core_rknd), allocatable, dimension(:,:) :: cloudy_updraft_frac
    real(kind=core_rknd), allocatable, dimension(:,:) :: cloudy_downdraft_frac
    real(kind=core_rknd), allocatable, dimension(:,:) :: Lscale
    real(kind=core_rknd), allocatable, dimension(:,:) :: rtm_ref
    real(kind=core_rknd), allocatable, dimension(:,:) :: thlm_ref
    real(kind=core_rknd), allocatable, dimension(:,:) :: um_ref
    real(kind=core_rknd), allocatable, dimension(:,:) :: vm_ref
    real(kind=core_rknd), allocatable, dimension(:,:) :: ug
    real(kind=core_rknd), allocatable, dimension(:,:) :: vg

    real(kind=core_rknd), allocatable, dimension(:,:) :: momentum_heights
    real(kind=core_rknd), allocatable, dimension(:,:) :: thermodynamic_heights
    real(kind=core_rknd), allocatable, dimension(:,:) :: wprtp_forcing
    real(kind=core_rknd), allocatable, dimension(:,:) :: wpthlp_forcing
    real(kind=core_rknd), allocatable, dimension(:,:) :: rtp2_forcing
    real(kind=core_rknd), allocatable, dimension(:,:) :: thlp2_forcing
    real(kind=core_rknd), allocatable, dimension(:,:) :: rtpthlp_forcing
    real(kind=core_rknd), allocatable, dimension(:,:) :: wm_zm
    real(kind=core_rknd), allocatable, dimension(:,:) :: rho_zm
    real(kind=core_rknd), allocatable, dimension(:,:) :: rho_ds_zm
    real(kind=core_rknd), allocatable, dimension(:,:) :: invrs_rho_ds_zm
    real(kind=core_rknd), allocatable, dimension(:,:) :: thv_ds_zm
    real(kind=core_rknd), allocatable, dimension(:,:) :: wpthlp
    real(kind=core_rknd), allocatable, dimension(:,:) :: wprtp
    real(kind=core_rknd), allocatable, dimension(:,:) :: wp2
    real(kind=core_rknd), allocatable, dimension(:,:) :: rtp2
    real(kind=core_rknd), allocatable, dimension(:,:) :: thlp2
    real(kind=core_rknd), allocatable, dimension(:,:) :: rtpthlp
    real(kind=core_rknd), allocatable, dimension(:,:) :: upwp
    real(kind=core_rknd), allocatable, dimension(:,:) :: vpwp
    real(kind=core_rknd), allocatable, dimension(:,:) :: up2
    real(kind=core_rknd), allocatable, dimension(:,:) :: vp2
    real(kind=core_rknd), allocatable, dimension(:,:) :: wpthvp
    real(kind=core_rknd), allocatable, dimension(:,:) :: rtpthvp
    real(kind=core_rknd), allocatable, dimension(:,:) :: thlpthvp
    real(kind=core_rknd), allocatable, dimension(:,:) :: uprcp
    real(kind=core_rknd), allocatable, dimension(:,:) :: vprcp
    real(kind=core_rknd), allocatable, dimension(:,:) :: rc_coef_zm
    real(kind=core_rknd), allocatable, dimension(:,:) :: wp4
    real(kind=core_rknd), allocatable, dimension(:,:) :: wp2up2
    real(kind=core_rknd), allocatable, dimension(:,:) :: wp2vp2
    real(kind=core_rknd), allocatable, dimension(:,:) :: upwp_pert
    real(kind=core_rknd), allocatable, dimension(:,:) :: vpwp_pert
    real(kind=core_rknd), allocatable, dimension(:,:) :: Kh_zm
    real(kind=core_rknd), allocatable, dimension(:,:) :: wprcp
    real(kind=core_rknd), allocatable, dimension(:,:) :: thlprcp
    real(kind=core_rknd), allocatable, dimension(:,:) :: invrs_tau_zm

    real(kind=core_rknd), allocatable, dimension(:,:,:) :: wphydrometp
    real(kind=core_rknd), allocatable, dimension(:,:,:) :: wp2hmp
    real(kind=core_rknd), allocatable, dimension(:,:,:) :: rtphmp_zt
    real(kind=core_rknd), allocatable, dimension(:,:,:) :: thlphmp_zt
    logical, dimension(hydromet_dim) :: l_mix_rat_hm

    real(kind=core_rknd), dimension(sclr_dim) :: sclr_tol
    real(kind=core_rknd), allocatable, dimension(:,:,:) :: sclrm_forcing
    real(kind=core_rknd), allocatable, dimension(:,:,:) :: sclrm
    real(kind=core_rknd), allocatable, dimension(:,:,:) :: sclrp3
    real(kind=core_rknd), allocatable, dimension(:,:,:) :: sclrp2
    real(kind=core_rknd), allocatable, dimension(:,:,:) :: sclrprtp
    real(kind=core_rknd), allocatable, dimension(:,:,:) :: sclrpthlp
    real(kind=core_rknd), allocatable, dimension(:,:,:) :: wpsclrp
    real(kind=core_rknd), allocatable, dimension(:,:,:) :: sclrpthvp
    real(kind=core_rknd), allocatable, dimension(:,:) :: wpsclrp_sfc

    real(kind=core_rknd), allocatable, dimension(:,:,:) :: edsclrm_forcing
    real(kind=core_rknd), allocatable, dimension(:,:,:) :: edsclrm
    real(kind=core_rknd), allocatable, dimension(:,:) :: wpedsclrp_sfc

    real(kind=core_rknd), allocatable, dimension(:) :: wpthlp_sfc
    real(kind=core_rknd), allocatable, dimension(:) :: wprtp_sfc
    real(kind=core_rknd), allocatable, dimension(:) :: upwp_sfc
    real(kind=core_rknd), allocatable, dimension(:) :: vpwp_sfc
    real(kind=core_rknd), allocatable, dimension(:) :: p_sfc
    real(kind=core_rknd), allocatable, dimension(:) :: upwp_sfc_pert
    real(kind=core_rknd), allocatable, dimension(:) :: vpwp_sfc_pert
    real(kind=core_rknd), allocatable, dimension(:) :: fcor
    real(kind=core_rknd), allocatable, dimension(:) :: fcor_y
    real(kind=core_rknd), allocatable, dimension(:) :: z_sfc
    real(kind=core_rknd), allocatable, dimension(:) :: host_dx
    real(kind=core_rknd), allocatable, dimension(:) :: host_dy
    real(kind=core_rknd), allocatable, dimension(:) :: sfc_elevation
    real(kind=core_rknd), allocatable, dimension(:) :: deltaz_batch
    real(kind=core_rknd), allocatable, dimension(:) :: zm_init_batch
    real(kind=core_rknd), allocatable, dimension(:) :: zm_top_batch
    real(kind=core_rknd) :: sfc_wind
    real(kind=core_rknd) :: cpm
    real(kind=core_rknd) :: dqc_dt
    real(kind=core_rknd) :: rho_floor
    real(kind=core_rknd) :: dz_layer
    real(kind=core_rknd) :: qc_nonneg
    real(kind=core_rknd) :: qv_nonneg

    type(err_info_type) :: err_info
    type(stats_type) :: stats

    nzt = kte - kts + 1
    nzm = nzt + 1
    i_end = min(ite, ide - 1)
    j_end = min(jte, jde - 1)
    ncol = i_end - its + 1

    if (nzt < 1 .or. nzm < 2 .or. ncol < 1) then
       call wrf_error_fatal('CLUBB_bl_scheme: invalid vertical extent')
    end if

    allocate(thlm(ncol,nzt), rtm(ncol,nzt), um(ncol,nzt), vm(ncol,nzt))
    allocate(thlm_old(ncol,nzt), rtm_old(ncol,nzt), um_old(ncol,nzt), vm_old(ncol,nzt))
    allocate(thlm_forcing(ncol,nzt), rtm_forcing(ncol,nzt), um_forcing(ncol,nzt), vm_forcing(ncol,nzt))
    allocate(wm_zt(ncol,nzt), rho_zt(ncol,nzt), rho_ds_zt(ncol,nzt), invrs_rho_ds_zt(ncol,nzt))
    allocate(thv_ds_zt(ncol,nzt), rfrzm(ncol,nzt), p_in_Pa(ncol,nzt), exner(ncol,nzt))
    allocate(rcm(ncol,nzt), cloud_frac(ncol,nzt), wp3(ncol,nzt), up3(ncol,nzt))
    allocate(vp3(ncol,nzt), rtp3(ncol,nzt), thlp3(ncol,nzt), wp2thvp(ncol,nzt))
    allocate(wp2up(ncol,nzt), wp2rtp(ncol,nzt), wp2thlp(ncol,nzt), wpup2(ncol,nzt))
    allocate(wpvp2(ncol,nzt), ice_supersat_frac(ncol,nzt), um_pert(ncol,nzt), vm_pert(ncol,nzt))
    allocate(Kh_zt(ncol,nzt), rcm_in_layer(ncol,nzt), cloud_cover(ncol,nzt))
    allocate(w_up_in_cloud(ncol,nzt), w_down_in_cloud(ncol,nzt))
    allocate(cloudy_updraft_frac(ncol,nzt), cloudy_downdraft_frac(ncol,nzt), Lscale(ncol,nzt))
    allocate(rtm_ref(ncol,nzt), thlm_ref(ncol,nzt), um_ref(ncol,nzt), vm_ref(ncol,nzt))
    allocate(ug(ncol,nzt), vg(ncol,nzt), thermodynamic_heights(ncol,nzt))

    allocate(momentum_heights(ncol,nzm), wprtp_forcing(ncol,nzm), wpthlp_forcing(ncol,nzm))
    allocate(rtp2_forcing(ncol,nzm), thlp2_forcing(ncol,nzm), rtpthlp_forcing(ncol,nzm))
    allocate(wm_zm(ncol,nzm), rho_zm(ncol,nzm), rho_ds_zm(ncol,nzm), invrs_rho_ds_zm(ncol,nzm))
    allocate(thv_ds_zm(ncol,nzm), wpthlp(ncol,nzm), wprtp(ncol,nzm), wp2(ncol,nzm))
    allocate(rtp2(ncol,nzm), thlp2(ncol,nzm), rtpthlp(ncol,nzm), upwp(ncol,nzm))
    allocate(vpwp(ncol,nzm), up2(ncol,nzm), vp2(ncol,nzm), wpthvp(ncol,nzm))
    allocate(rtpthvp(ncol,nzm), thlpthvp(ncol,nzm), uprcp(ncol,nzm), vprcp(ncol,nzm))
    allocate(rc_coef_zm(ncol,nzm), wp4(ncol,nzm), wp2up2(ncol,nzm), wp2vp2(ncol,nzm))
    allocate(upwp_pert(ncol,nzm), vpwp_pert(ncol,nzm), Kh_zm(ncol,nzm), wprcp(ncol,nzm))
    allocate(thlprcp(ncol,nzm), invrs_tau_zm(ncol,nzm))

    allocate(wphydrometp(ncol,nzm,hydromet_dim))
    allocate(wp2hmp(ncol,nzt,hydromet_dim), rtphmp_zt(ncol,nzt,hydromet_dim))
    allocate(thlphmp_zt(ncol,nzt,hydromet_dim))
    allocate(sclrm_forcing(ncol,nzt,sclr_dim), sclrm(ncol,nzt,sclr_dim), sclrp3(ncol,nzt,sclr_dim))
    allocate(sclrp2(ncol,nzm,sclr_dim), sclrprtp(ncol,nzm,sclr_dim))
    allocate(sclrpthlp(ncol,nzm,sclr_dim), wpsclrp(ncol,nzm,sclr_dim))
    allocate(sclrpthvp(ncol,nzm,sclr_dim), wpsclrp_sfc(ncol,sclr_dim))
    allocate(edsclrm_forcing(ncol,nzt,edsclr_dim), edsclrm(ncol,nzt,edsclr_dim))
    allocate(wpedsclrp_sfc(ncol,edsclr_dim))

    allocate(wpthlp_sfc(ncol), wprtp_sfc(ncol), upwp_sfc(ncol), vpwp_sfc(ncol))
    allocate(p_sfc(ncol), upwp_sfc_pert(ncol), vpwp_sfc_pert(ncol))
    allocate(fcor(ncol), fcor_y(ncol), z_sfc(ncol), host_dx(ncol), host_dy(ncol))
    allocate(sfc_elevation(ncol), deltaz_batch(ncol), zm_init_batch(ncol), zm_top_batch(ncol))

    call init_default_err_info_api(ncol, err_info)

    sclr_idx%iisclr_rt = -1
    sclr_idx%iisclr_thl = -1
    sclr_idx%iisclr_CO2 = -1
    sclr_idx%iiedsclr_rt = -1
    sclr_idx%iiedsclr_thl = -1
    sclr_idx%iiedsclr_CO2 = -1

    stats%enabled = .false.
    stats%l_sample = .false.
    stats%l_last_sample = .false.

    thlm_forcing = 0.0_core_rknd
    rtm_forcing = 0.0_core_rknd
    um_forcing = 0.0_core_rknd
    vm_forcing = 0.0_core_rknd
    wprtp_forcing = 0.0_core_rknd
    wpthlp_forcing = 0.0_core_rknd
    rtp2_forcing = 0.0_core_rknd
    thlp2_forcing = 0.0_core_rknd
    rtpthlp_forcing = 0.0_core_rknd
    sclrm_forcing = 0.0_core_rknd
    edsclrm_forcing = 0.0_core_rknd
    sclr_tol = 0.0_core_rknd
    l_mix_rat_hm = .true.

    wphydrometp = 0.0_core_rknd
    wp2hmp = 0.0_core_rknd
    rtphmp_zt = 0.0_core_rknd
    thlphmp_zt = 0.0_core_rknd

    wpsclrp = 0.0_core_rknd
    sclrp2 = 0.0_core_rknd
    sclrp3 = 0.0_core_rknd
    sclrprtp = 0.0_core_rknd
    sclrpthlp = 0.0_core_rknd
    sclrpthvp = 0.0_core_rknd
    sclrm = 0.0_core_rknd
    edsclrm = 0.0_core_rknd
    wpsclrp_sfc = 0.0_core_rknd
    wpedsclrp_sfc = 0.0_core_rknd

    fcor = 0.0_core_rknd
    fcor_y = 0.0_core_rknd
    upwp_sfc_pert = 0.0_core_rknd
    vpwp_sfc_pert = 0.0_core_rknd
    host_dx = real(dx, kind=core_rknd)
    host_dy = real(dy, kind=core_rknd)
    deltaz_batch = deltaz
    zm_init_batch = zm_init
    zm_top_batch = zm_top
    rtm_ref = 0.0_core_rknd
    thlm_ref = 0.0_core_rknd
    um_ref = 0.0_core_rknd
    vm_ref = 0.0_core_rknd
    ug = 0.0_core_rknd
    vg = 0.0_core_rknd

    do j = jts, j_end
       up3 = 0.0_core_rknd
       vp3 = 0.0_core_rknd
       rtp3 = 0.0_core_rknd
       thlp3 = 0.0_core_rknd
       wp2thvp = 0.0_core_rknd
       wp2up = 0.0_core_rknd
       wp2rtp = 0.0_core_rknd
       wp2thlp = 0.0_core_rknd
       wpup2 = 0.0_core_rknd
       wpvp2 = 0.0_core_rknd
       ice_supersat_frac = 0.0_core_rknd
       um_pert = 0.0_core_rknd
       vm_pert = 0.0_core_rknd
       Kh_zt = 0.0_core_rknd
       rcm_in_layer = 0.0_core_rknd
       cloud_cover = 0.0_core_rknd
       w_up_in_cloud = 0.0_core_rknd
       w_down_in_cloud = 0.0_core_rknd
       cloudy_updraft_frac = 0.0_core_rknd
       cloudy_downdraft_frac = 0.0_core_rknd
       Lscale = 0.0_core_rknd
       wpthvp = 0.0_core_rknd
       rtpthvp = 0.0_core_rknd
       thlpthvp = 0.0_core_rknd
       uprcp = 0.0_core_rknd
       vprcp = 0.0_core_rknd
       rc_coef_zm = 0.0_core_rknd
       wp4 = 0.0_core_rknd
       wp2up2 = 0.0_core_rknd
       wp2vp2 = 0.0_core_rknd
       upwp_pert = 0.0_core_rknd
       vpwp_pert = 0.0_core_rknd
       Kh_zm = 0.0_core_rknd
       wprcp = 0.0_core_rknd
       thlprcp = 0.0_core_rknd
       invrs_tau_zm = 0.0_core_rknd

       do km = 1, nzm
          k = kts + km - 1
          do i = its, i_end
             ic = i - its + 1
             momentum_heights(ic,km) = real(z_at_w(i,k,j), kind=core_rknd)
          end do
       end do

       do kk = 1, nzt
          k = kts + kk - 1
          do i = its, i_end
             ic = i - its + 1
             thermodynamic_heights(ic,kk) = real(z(i,k,j), kind=core_rknd)
          end do
       end do

       sfc_elevation = momentum_heights(:,1)

       if (.not. clubb_core_ready) then
          call initialize_clubb_core(                                          &
               ncol, nzm, nzt, momentum_heights, thermodynamic_heights,       &
               err_info)
       end if

       if (clubb_ncol /= ncol .or. clubb_nzm /= nzm .or. clubb_nzt /= nzt) then
          call wrf_error_fatal('CLUBB_bl_scheme: CLUBB batch or vertical level count changed after setup')
       end if

       call setup_grid_heights_api(                                             &
            nzm, nzt, ncol, l_implemented, l_ascending_grid, grid_type,          &
            deltaz_batch, zm_init_batch, momentum_heights, gr,                  &
            thermodynamic_heights, err_info                                     )

       call fatal_if_clubb_error('CLUBB_bl_scheme: setup_grid_heights', err_info)

       call calc_derrived_params_api(                                           &
            gr, ncol, grid_type, deltaz_batch, clubb_params,                    &
            clubb_config_flags%l_prescribed_avg_deltaz,                         &
            nu_vert_res_dep, lmin, mixt_frac_max_mag                            )

       do kk = 1, nzt
          k = kts + kk - 1
          do i = its, i_end
             ic = i - its + 1
             um(ic,kk) = real(u_phy(i,k,j), kind=core_rknd)
             vm(ic,kk) = real(v_phy(i,k,j), kind=core_rknd)
             p_in_Pa(ic,kk) = real(p_phy(i,k,j), kind=core_rknd)
             exner(ic,kk) = real(pi_phy(i,k,j), kind=core_rknd)
             rho_zt(ic,kk) = max(real(rho(i,k,j), kind=core_rknd), eps_rho)
             dz_layer = max(real(z_at_w(i,k+1,j) - z_at_w(i,k,j), kind=core_rknd), eps_height)
             rho_ds_zt(ic,kk) = max(real(p8w(i,k,j) - p8w(i,k+1,j), kind=core_rknd) &
                                     / (real(g, kind=core_rknd) * dz_layer), eps_rho)
             invrs_rho_ds_zt(ic,kk) = 1.0_core_rknd / rho_ds_zt(ic,kk)
             qc_nonneg = max(real(qc_curr(i,k,j), kind=core_rknd), 0.0_core_rknd)
             qv_nonneg = max(real(qv_curr(i,k,j), kind=core_rknd), 0.0_core_rknd)
             thv_ds_zt(ic,kk) = real(th_phy(i,k,j), kind=core_rknd)                  &
                                * (1.0_core_rknd + 0.61_core_rknd * qv_nonneg        &
                                   - qc_nonneg)
             rfrzm(ic,kk) = 0.0_core_rknd

             wm_zt(ic,kk) = 0.5_core_rknd * real(w(i,k,j) + w(i,k+1,j), kind=core_rknd)

             thlm(ic,kk) = real(th_phy(i,k,j), kind=core_rknd)                  &
                           - real(xlv / cp, kind=core_rknd)                     &
                           * real(qc_curr(i,k,j), kind=core_rknd) / exner(ic,kk)
             rtm(ic,kk) = real(qv_curr(i,k,j) + qc_curr(i,k,j), kind=core_rknd)
             rcm(ic,kk) = max(real(rcm_CLUBB(i,k,j), kind=core_rknd),           &
                              real(qc_curr(i,k,j), kind=core_rknd))
             cloud_frac(ic,kk) = min(1.0_core_rknd, max(0.0_core_rknd,          &
                                      real(cf_CLUBB(i,k,j), kind=core_rknd)))

             thlm_old(ic,kk) = thlm(ic,kk)
             rtm_old(ic,kk) = rtm(ic,kk)
             um_old(ic,kk) = um(ic,kk)
             vm_old(ic,kk) = vm(ic,kk)
             wp3(ic,kk) = real(wp3_sgs(i,k,j), kind=core_rknd)
          end do
       end do

       do km = 1, nzm
          k = kts + km - 1
          do i = its, i_end
             ic = i - its + 1
             wpthlp(ic,km) = real(wpthlp_sgs(i,k,j), kind=core_rknd)
             wprtp(ic,km) = real(wprtp_sgs(i,k,j), kind=core_rknd)
             wp2(ic,km) = max(real(wp2_sgs(i,k,j), kind=core_rknd), w_tol_sqd)
             rtp2(ic,km) = max(real(rtp2_sgs(i,k,j), kind=core_rknd), rt_tol**2)
             thlp2(ic,km) = max(real(thlp2_sgs(i,k,j), kind=core_rknd), thl_tol**2)
             rtpthlp(ic,km) = real(rtpthlp_sgs(i,k,j), kind=core_rknd)
             upwp(ic,km) = real(upwp_sgs(i,k,j), kind=core_rknd)
             vpwp(ic,km) = real(vpwp_sgs(i,k,j), kind=core_rknd)
             up2(ic,km) = max(real(up2_sgs(i,k,j), kind=core_rknd), w_tol_sqd)
             vp2(ic,km) = max(real(vp2_sgs(i,k,j), kind=core_rknd), w_tol_sqd)
             wm_zm(ic,km) = real(w(i,k,j), kind=core_rknd)
          end do
       end do

       rho_zm = max(zt2zm_api(nzm, nzt, ncol, gr, rho_zt), eps_rho)
       rho_zm(:,1) = rho_zt(:,1)
       rho_zm(:,nzm) = rho_zt(:,nzt)

       rho_ds_zm = max(zt2zm_api(nzm, nzt, ncol, gr, rho_ds_zt), eps_rho)
       rho_ds_zm(:,1) = rho_ds_zt(:,1)
       rho_ds_zm(:,nzm) = rho_ds_zt(:,nzt)
       invrs_rho_ds_zm = 1.0_core_rknd / rho_ds_zm
       thv_ds_zm = zt2zm_api(nzm, nzt, ncol, gr, thv_ds_zt)
       thv_ds_zm(:,1) = thv_ds_zt(:,1)
       thv_ds_zm(:,nzm) = thv_ds_zt(:,nzt)

       do i = its, i_end
          ic = i - its + 1
          rho_floor = max(rho_zm(ic,1), eps_rho)
          sfc_wind = max(sqrt(um(ic,1)**2 + vm(ic,1)**2), eps_wind)
          cpm = real(cp, kind=core_rknd) * (1.0_core_rknd + 0.8_core_rknd * max(rtm(ic,1), 0.0_core_rknd))
          wpthlp_sfc(ic) = real(hfx(i,j), kind=core_rknd) / (cpm * rho_floor)
          wprtp_sfc(ic) = real(qfx(i,j), kind=core_rknd) / rho_floor
          upwp_sfc(ic) = -real(ust(i,j), kind=core_rknd)**2 * um(ic,1) / sfc_wind
          vpwp_sfc(ic) = -real(ust(i,j), kind=core_rknd)**2 * vm(ic,1) / sfc_wind
          p_sfc(ic) = real(p8w(i,kts,j), kind=core_rknd)
          z_sfc(ic) = momentum_heights(ic,1)
       end do

       call advance_clubb_core_api(                                              &
            gr, nzm, nzt, ncol, l_implemented, real(dtbl, kind=core_rknd),       &
            fcor, fcor_y, sfc_elevation, hydromet_dim,                           &
            sclr_dim, sclr_tol, edsclr_dim, sclr_idx,                            &
            thlm_forcing, rtm_forcing, um_forcing, vm_forcing,                   &
            sclrm_forcing, edsclrm_forcing, wprtp_forcing,                       &
            wpthlp_forcing, rtp2_forcing, thlp2_forcing,                         &
            rtpthlp_forcing, wm_zm, wm_zt,                                       &
            wpthlp_sfc, wprtp_sfc, upwp_sfc, vpwp_sfc, p_sfc,                    &
            wpsclrp_sfc, wpedsclrp_sfc, upwp_sfc_pert, vpwp_sfc_pert,            &
            rtm_ref, thlm_ref, um_ref, vm_ref, ug, vg,                           &
            p_in_Pa, rho_zm, rho_zt, exner,                                      &
            rho_ds_zm, rho_ds_zt, invrs_rho_ds_zm,                               &
            invrs_rho_ds_zt, thv_ds_zm, thv_ds_zt,                               &
            l_mix_rat_hm, rfrzm,                                                 &
            wphydrometp, wp2hmp, rtphmp_zt, thlphmp_zt,                          &
            host_dx, host_dy, clubb_params, nu_vert_res_dep, lmin,               &
            mixt_frac_max_mag, theta0, ts_nudge,                                 &
            rtm_min, rtm_nudge_max_altitude,                                     &
            clubb_config_flags, stats,                                           &
            um, vm, upwp, vpwp, up2, vp2, up3, vp3,                              &
            thlm, rtm, wprtp, wpthlp,                                            &
            wp2, wp3, rtp2, rtp3, thlp2, thlp3, rtpthlp,                         &
            sclrm, sclrp2, sclrp3, sclrprtp, sclrpthlp,                          &
            wpsclrp, edsclrm, err_info,                                          &
            rcm, cloud_frac,                                                     &
            wpthvp, wp2thvp, wp2up, rtpthvp, thlpthvp,                           &
            sclrpthvp,                                                           &
            wp2rtp, wp2thlp, uprcp, vprcp, rc_coef_zm, wp4,                      &
            wpup2, wpvp2, wp2up2, wp2vp2, ice_supersat_frac,                     &
            um_pert, vm_pert, upwp_pert, vpwp_pert,                              &
            pdf_params, pdf_params_zm, pdf_implicit_coefs_terms,                 &
            Kh_zm, Kh_zt, thlprcp, wprcp, w_up_in_cloud, w_down_in_cloud,        &
            cloudy_updraft_frac, cloudy_downdraft_frac,                          &
            rcm_in_layer, cloud_cover, invrs_tau_zm, Lscale                      )

       call fatal_if_clubb_error('CLUBB_bl_scheme: advance_clubb_core_api', err_info)

       do i = its, i_end
          ic = i - its + 1
          call fatal_if_bad_column(i, j, thlm(ic,:), rtm(ic,:), um(ic,:), vm(ic,:), &
                                   wp2(ic,:), cloud_frac(ic,:))
       end do

       do i = its, i_end
          ic = i - its + 1
          pblh(i,j) = real(diagnose_pblh_column(                                &
                            nzt, nzm, real(xland(i,j), kind=core_rknd),          &
                            momentum_heights(ic,:), thermodynamic_heights(ic,:),  &
                            thlm(ic,:), rtm(ic,:), rcm(ic,:), exner(ic,:),        &
                            wp2(ic,:), up2(ic,:), vp2(ic,:)                      ))
       end do

       do km = 1, nzm
          k = kts + km - 1
          do i = its, i_end
             ic = i - its + 1
             wpthlp_sgs(i,k,j) = real(wpthlp(ic,km))
             wprtp_sgs(i,k,j) = real(wprtp(ic,km))
             wp2_sgs(i,k,j) = real(wp2(ic,km))
             rtp2_sgs(i,k,j) = real(rtp2(ic,km))
             thlp2_sgs(i,k,j) = real(thlp2(ic,km))
             rtpthlp_sgs(i,k,j) = real(rtpthlp(ic,km))
             upwp_sgs(i,k,j) = real(upwp(ic,km))
             vpwp_sgs(i,k,j) = real(vpwp(ic,km))
             up2_sgs(i,k,j) = real(up2(ic,km))
             vp2_sgs(i,k,j) = real(vp2(ic,km))
          end do
       end do

       do kk = 1, nzt
          k = kts + kk - 1
          do i = its, i_end
             ic = i - its + 1
             wp3_sgs(i,k,j) = real(wp3(ic,kk))
             rcm_CLUBB(i,k,j) = real(max(rcm(ic,kk), 0.0_core_rknd))
             cf_CLUBB(i,k,j) = real(min(1.0_core_rknd, max(0.0_core_rknd, cloud_frac(ic,kk))))
             cldfra(i,k,j) = cf_CLUBB(i,k,j)

             dqc_dt = (max(rcm(ic,kk), 0.0_core_rknd)                          &
                       - real(qc_curr(i,k,j), kind=core_rknd))                  &
                      / real(dtbl, kind=core_rknd)

             rublten(i,k,j) = real((um(ic,kk) - um_old(ic,kk)) / real(dtbl, kind=core_rknd))
             rvblten(i,k,j) = real((vm(ic,kk) - vm_old(ic,kk)) / real(dtbl, kind=core_rknd))
             rqcblten(i,k,j) = real(dqc_dt)
             rqvblten(i,k,j) = real((rtm(ic,kk) - rtm_old(ic,kk)) / real(dtbl, kind=core_rknd) - dqc_dt)
             rthblten(i,k,j) = real((thlm(ic,kk) - thlm_old(ic,kk)) / real(dtbl, kind=core_rknd) &
                                + real(xlv / cp, kind=core_rknd) * dqc_dt / exner(ic,kk))
          end do
       end do
    end do

    call cleanup_err_info_api(err_info)

  end subroutine CLUBB_bl_scheme

  function diagnose_pblh_column(nzt, nzm, landsea, momentum_heights,            &
                                thermodynamic_heights, thlm, rtm, rcm, exner,  &
                                wp2, up2, vp2) result(pblh_column)

    implicit none

    integer, intent(in) :: nzt
    integer, intent(in) :: nzm
    real(kind=core_rknd), intent(in) :: landsea
    real(kind=core_rknd), dimension(nzm), intent(in) :: momentum_heights
    real(kind=core_rknd), dimension(nzt), intent(in) :: thermodynamic_heights
    real(kind=core_rknd), dimension(nzt), intent(in) :: thlm
    real(kind=core_rknd), dimension(nzt), intent(in) :: rtm
    real(kind=core_rknd), dimension(nzt), intent(in) :: rcm
    real(kind=core_rknd), dimension(nzt), intent(in) :: exner
    real(kind=core_rknd), dimension(nzm), intent(in) :: wp2
    real(kind=core_rknd), dimension(nzm), intent(in) :: up2
    real(kind=core_rknd), dimension(nzm), intent(in) :: vp2

    real(kind=core_rknd) :: pblh_column
    real(kind=core_rknd), dimension(nzt) :: theta_v
    real(kind=core_rknd), dimension(nzt) :: qke
    real(kind=core_rknd), dimension(nzt) :: zt_agl
    real(kind=core_rknd) :: sfc_height
    real(kind=core_rknd) :: qv_nonneg
    real(kind=core_rknd) :: qc_nonneg
    real(kind=core_rknd) :: theta
    real(kind=core_rknd) :: min_theta_v
    real(kind=core_rknd) :: delta_theta_v
    real(kind=core_rknd) :: target_theta_v
    real(kind=core_rknd) :: pblh_theta
    real(kind=core_rknd) :: pblh_tke
    real(kind=core_rknd) :: qke_surface
    real(kind=core_rknd) :: tke_eps
    real(kind=core_rknd) :: tke_now
    real(kind=core_rknd) :: tke_prev
    real(kind=core_rknd) :: denom
    real(kind=core_rknd) :: frac
    real(kind=core_rknd) :: blend_weight
    real(kind=core_rknd) :: first_mass_height
    integer :: k
    integer :: kthv

    if (nzt < 2 .or. nzm < 3) then
       pblh_column = 0.0_core_rknd
       return
    end if

    sfc_height = momentum_heights(1)

    do k = 1, nzt
       zt_agl(k) = max(thermodynamic_heights(k) - sfc_height, 0.0_core_rknd)
       qc_nonneg = max(rcm(k), 0.0_core_rknd)
       qv_nonneg = max(rtm(k) - qc_nonneg, 0.0_core_rknd)
       theta = thlm(k) + real(xlv / cp, kind=core_rknd) * qc_nonneg        &
                       / max(exner(k), eps_exner)
       theta_v(k) = theta * (1.0_core_rknd + 0.61_core_rknd * qv_nonneg    &
                             - qc_nonneg)
       qke(k) = max(0.5_core_rknd * (wp2(k) + wp2(k+1) + up2(k) + up2(k+1) &
                                     + vp2(k) + vp2(k+1)), 0.0_core_rknd)
    end do

    first_mass_height = max(zt_agl(1), 0.0_core_rknd)

    min_theta_v = huge(min_theta_v)
    kthv = 1
    do k = 1, nzt
       if (zt_agl(k) <= 200.0_core_rknd) then
          if (theta_v(k) < min_theta_v) then
             min_theta_v = theta_v(k)
             kthv = k
          end if
       end if
    end do

    if (min_theta_v == huge(min_theta_v)) then
       min_theta_v = theta_v(1)
       kthv = 1
    end if

    if (landsea - 1.5_core_rknd >= 0.0_core_rknd) then
       delta_theta_v = 1.0_core_rknd
    else
       delta_theta_v = 1.25_core_rknd
    end if

    target_theta_v = min_theta_v + delta_theta_v
    pblh_theta = first_mass_height

    do k = max(kthv + 1, 2), nzt
       if (theta_v(k) >= target_theta_v) then
          denom = max(theta_v(k) - theta_v(k-1), eps_height)
          frac = min(max((target_theta_v - theta_v(k-1)) / denom,          &
                         0.0_core_rknd), 1.0_core_rknd)
          pblh_theta = zt_agl(k-1) + frac * (zt_agl(k) - zt_agl(k-1))
          exit
       end if
    end do

    qke_surface = max(qke(1), 0.0_core_rknd)
    tke_eps = max(qke_surface / 40.0_core_rknd, 0.02_core_rknd)
    pblh_tke = first_mass_height

    do k = 2, nzt
       tke_now = max(0.5_core_rknd * qke(k), 0.0_core_rknd)
       tke_prev = max(0.5_core_rknd * qke(k-1), 0.0_core_rknd)
       if (tke_now <= tke_eps) then
          denom = max(tke_prev - tke_now, eps_height)
          frac = min(max((tke_prev - tke_eps) / denom, 0.0_core_rknd),      &
                     1.0_core_rknd)
          pblh_tke = zt_agl(k-1) + frac * (zt_agl(k) - zt_agl(k-1))
          exit
       end if
    end do

    pblh_tke = min(pblh_tke, pblh_theta + 350.0_core_rknd)
    pblh_tke = max(pblh_tke, max(pblh_theta - 350.0_core_rknd, first_mass_height))

    blend_weight = 0.5_core_rknd                                            &
                   * tanh((pblh_theta - 200.0_core_rknd) / 400.0_core_rknd) &
                   + 0.5_core_rknd
    if (qke_surface > 0.05_core_rknd) then
       pblh_column = pblh_tke * (1.0_core_rknd - blend_weight)              &
                     + pblh_theta * blend_weight
    else
       pblh_column = pblh_theta
    end if

    pblh_column = max(pblh_column, 0.0_core_rknd)

  end function diagnose_pblh_column

  subroutine initialize_clubb_core(                                            &
       ncol, nzm, nzt, momentum_heights, thermodynamic_heights, err_info)

    implicit none

    integer, intent(in) :: ncol
    integer, intent(in) :: nzm
    integer, intent(in) :: nzt
    real(kind=core_rknd), dimension(ncol,nzm), intent(in) :: momentum_heights
    real(kind=core_rknd), dimension(ncol,nzt), intent(in) :: thermodynamic_heights
    type(err_info_type), intent(inout) :: err_info

    real(kind=core_rknd), dimension(ncol) :: deltaz_batch
    real(kind=core_rknd), dimension(ncol) :: zm_init_batch
    real(kind=core_rknd), dimension(ncol) :: zm_top_batch
    real(kind=core_rknd), dimension(ncol) :: sfc_elevation

    call initialize_clubb_config()

    if (allocated(clubb_params)) then
       deallocate(clubb_params)
    end if
    allocate(clubb_params(ncol,nparams))
    call initialize_clubb_parameters()

    call check_clubb_settings_api(ncol, clubb_params, l_implemented, .false.,     &
                                  clubb_config_flags, err_info)
    call fatal_if_clubb_error('CLUBB_bl_scheme: check_clubb_settings', err_info)

    sfc_elevation = momentum_heights(:,1)
    deltaz_batch = deltaz
    zm_init_batch = zm_init
    zm_top_batch = zm_top

    call setup_grid_api(nzm, ncol, sfc_elevation, l_implemented,                  &
                        l_ascending_grid, grid_type, deltaz_batch,                &
                        zm_init_batch, zm_top_batch, momentum_heights,            &
                        thermodynamic_heights, gr, err_info)
    call fatal_if_clubb_error('CLUBB_bl_scheme: setup_grid', err_info)

    call calc_derrived_params_api(                                                &
         gr, ncol, grid_type, deltaz_batch, clubb_params,                         &
         clubb_config_flags%l_prescribed_avg_deltaz,                              &
         nu_vert_res_dep, lmin, mixt_frac_max_mag                                 )

    call check_parameters_api(ncol, clubb_params, lmin, err_info)
    call fatal_if_clubb_error('CLUBB_bl_scheme: check_parameters', err_info)

    call init_pdf_params_api(nzt, ncol, pdf_params)
    call init_pdf_params_api(nzm, ncol, pdf_params_zm)
    call init_pdf_implicit_coefs_terms_api(nzt, ncol, sclr_dim, pdf_implicit_coefs_terms)

    clubb_ncol = ncol
    clubb_nzm = nzm
    clubb_nzt = nzt
    clubb_core_ready = .true.

  end subroutine initialize_clubb_core

  subroutine initialize_clubb_parameters()

    implicit none

    call wrf_message('CLUBB: initializing tunable parameters from WRF namelist entries')
    clubb_params(:,iC1) = real(                                      &
         model_config_rec%clubb_c1, kind=core_rknd)
    clubb_params(:,iC1b) = real(                                      &
         model_config_rec%clubb_c1b, kind=core_rknd)
    clubb_params(:,iC1c) = real(                                      &
         model_config_rec%clubb_c1c, kind=core_rknd)
    clubb_params(:,iC2rt) = real(                                      &
         model_config_rec%clubb_c2rt, kind=core_rknd)
    clubb_params(:,iC2thl) = real(                                      &
         model_config_rec%clubb_c2thl, kind=core_rknd)
    clubb_params(:,iC2rtthl) = real(                                      &
         model_config_rec%clubb_c2rtthl, kind=core_rknd)
    clubb_params(:,iC4) = real(                                      &
         model_config_rec%clubb_c4, kind=core_rknd)
    clubb_params(:,iC_uu_shr) = real(                                      &
         model_config_rec%clubb_c_uu_shr, kind=core_rknd)
    clubb_params(:,iC_uu_buoy) = real(                                      &
         model_config_rec%clubb_c_uu_buoy, kind=core_rknd)
    clubb_params(:,iC6rt) = real(                                      &
         model_config_rec%clubb_c6rt, kind=core_rknd)
    clubb_params(:,iC6rtb) = real(                                      &
         model_config_rec%clubb_c6rtb, kind=core_rknd)
    clubb_params(:,iC6rtc) = real(                                      &
         model_config_rec%clubb_c6rtc, kind=core_rknd)
    clubb_params(:,iC6thl) = real(                                      &
         model_config_rec%clubb_c6thl, kind=core_rknd)
    clubb_params(:,iC6thlb) = real(                                      &
         model_config_rec%clubb_c6thlb, kind=core_rknd)
    clubb_params(:,iC6thlc) = real(                                      &
         model_config_rec%clubb_c6thlc, kind=core_rknd)
    clubb_params(:,iC7) = real(                                      &
         model_config_rec%clubb_c7, kind=core_rknd)
    clubb_params(:,iC7b) = real(                                      &
         model_config_rec%clubb_c7b, kind=core_rknd)
    clubb_params(:,iC7c) = real(                                      &
         model_config_rec%clubb_c7c, kind=core_rknd)
    clubb_params(:,iC8) = real(                                      &
         model_config_rec%clubb_c8, kind=core_rknd)
    clubb_params(:,iC8b) = real(                                      &
         model_config_rec%clubb_c8b, kind=core_rknd)
    clubb_params(:,iC10) = real(                                      &
         model_config_rec%clubb_c10, kind=core_rknd)
    clubb_params(:,iC11) = real(                                      &
         model_config_rec%clubb_c11, kind=core_rknd)
    clubb_params(:,iC11b) = real(                                      &
         model_config_rec%clubb_c11b, kind=core_rknd)
    clubb_params(:,iC11c) = real(                                      &
         model_config_rec%clubb_c11c, kind=core_rknd)
    clubb_params(:,iC12) = real(                                      &
         model_config_rec%clubb_c12, kind=core_rknd)
    clubb_params(:,iC13) = real(                                      &
         model_config_rec%clubb_c13, kind=core_rknd)
    clubb_params(:,iC14) = real(                                      &
         model_config_rec%clubb_c14, kind=core_rknd)
    clubb_params(:,iC_wp2_pr_dfsn) = real(                                      &
         model_config_rec%clubb_c_wp2_pr_dfsn, kind=core_rknd)
    clubb_params(:,iC_wp3_pr_tp) = real(                                      &
         model_config_rec%clubb_c_wp3_pr_tp, kind=core_rknd)
    clubb_params(:,iC_wp3_pr_turb) = real(                                      &
         model_config_rec%clubb_c_wp3_pr_turb, kind=core_rknd)
    clubb_params(:,iC_wp3_pr_dfsn) = real(                                      &
         model_config_rec%clubb_c_wp3_pr_dfsn, kind=core_rknd)
    clubb_params(:,iC_wp2_splat) = real(                                      &
         model_config_rec%clubb_c_wp2_splat, kind=core_rknd)
    clubb_params(:,iC6rt_Lscale0) = real(                                      &
         model_config_rec%clubb_c6rt_lscale0, kind=core_rknd)
    clubb_params(:,iC6thl_Lscale0) = real(                                      &
         model_config_rec%clubb_c6thl_lscale0, kind=core_rknd)
    clubb_params(:,iC7_Lscale0) = real(                                      &
         model_config_rec%clubb_c7_lscale0, kind=core_rknd)
    clubb_params(:,iwpxp_L_thresh) = real(                                      &
         model_config_rec%clubb_wpxp_l_thresh, kind=core_rknd)
    clubb_params(:,ic_K) = real(                                      &
         model_config_rec%clubb_c_k, kind=core_rknd)
    clubb_params(:,ic_K1) = real(                                      &
         model_config_rec%clubb_c_k1, kind=core_rknd)
    clubb_params(:,inu1) = real(                                      &
         model_config_rec%clubb_nu1, kind=core_rknd)
    clubb_params(:,ic_K2) = real(                                      &
         model_config_rec%clubb_c_k2, kind=core_rknd)
    clubb_params(:,inu2) = real(                                      &
         model_config_rec%clubb_nu2, kind=core_rknd)
    clubb_params(:,ic_K6) = real(                                      &
         model_config_rec%clubb_c_k6, kind=core_rknd)
    clubb_params(:,inu6) = real(                                      &
         model_config_rec%clubb_nu6, kind=core_rknd)
    clubb_params(:,ic_K8) = real(                                      &
         model_config_rec%clubb_c_k8, kind=core_rknd)
    clubb_params(:,inu8) = real(                                      &
         model_config_rec%clubb_nu8, kind=core_rknd)
    clubb_params(:,ic_K9) = real(                                      &
         model_config_rec%clubb_c_k9, kind=core_rknd)
    clubb_params(:,inu9) = real(                                      &
         model_config_rec%clubb_nu9, kind=core_rknd)
    clubb_params(:,inu10) = real(                                      &
         model_config_rec%clubb_nu10, kind=core_rknd)
    clubb_params(:,ic_K_hm) = real(                                      &
         model_config_rec%clubb_c_k_hm, kind=core_rknd)
    clubb_params(:,ic_K_hmb) = real(                                      &
         model_config_rec%clubb_c_k_hmb, kind=core_rknd)
    clubb_params(:,iK_hm_min_coef) = real(                                      &
         model_config_rec%clubb_k_hm_min_coef, kind=core_rknd)
    clubb_params(:,inu_hm) = real(                                      &
         model_config_rec%clubb_nu_hm, kind=core_rknd)
    clubb_params(:,islope_coef_spread_DG_means_w) = real(                                      &
         model_config_rec%clubb_slope_coef_spread_dg_means_w, kind=core_rknd)
    clubb_params(:,ipdf_component_stdev_factor_w) = real(                                      &
         model_config_rec%clubb_pdf_component_stdev_factor_w, kind=core_rknd)
    clubb_params(:,icoef_spread_DG_means_rt) = real(                                      &
         model_config_rec%clubb_coef_spread_dg_means_rt, kind=core_rknd)
    clubb_params(:,icoef_spread_DG_means_thl) = real(                                      &
         model_config_rec%clubb_coef_spread_dg_means_thl, kind=core_rknd)
    clubb_params(:,igamma_coef) = real(                                      &
         model_config_rec%clubb_gamma_coef, kind=core_rknd)
    clubb_params(:,igamma_coefb) = real(                                      &
         model_config_rec%clubb_gamma_coefb, kind=core_rknd)
    clubb_params(:,igamma_coefc) = real(                                      &
         model_config_rec%clubb_gamma_coefc, kind=core_rknd)
    clubb_params(:,imu) = real(                                      &
         model_config_rec%clubb_mu, kind=core_rknd)
    clubb_params(:,ibeta) = real(                                      &
         model_config_rec%clubb_beta, kind=core_rknd)
    clubb_params(:,ilmin_coef) = real(                                      &
         model_config_rec%clubb_lmin_coef, kind=core_rknd)
    clubb_params(:,iomicron) = real(                                      &
         model_config_rec%clubb_omicron, kind=core_rknd)
    clubb_params(:,izeta_vrnce_rat) = real(                                      &
         model_config_rec%clubb_zeta_vrnce_rat, kind=core_rknd)
    clubb_params(:,iupsilon_precip_frac_rat) = real(                                      &
         model_config_rec%clubb_upsilon_precip_frac_rat, kind=core_rknd)
    clubb_params(:,ilambda0_stability_coef) = real(                                      &
         model_config_rec%clubb_lambda0_stability_coef, kind=core_rknd)
    clubb_params(:,imult_coef) = real(                                      &
         model_config_rec%clubb_mult_coef, kind=core_rknd)
    clubb_params(:,itaumin) = real(                                      &
         model_config_rec%clubb_taumin, kind=core_rknd)
    clubb_params(:,itaumax) = real(                                      &
         model_config_rec%clubb_taumax, kind=core_rknd)
    clubb_params(:,iLscale_mu_coef) = real(                                      &
         model_config_rec%clubb_lscale_mu_coef, kind=core_rknd)
    clubb_params(:,iLscale_pert_coef) = real(                                      &
         model_config_rec%clubb_lscale_pert_coef, kind=core_rknd)
    clubb_params(:,ialpha_corr) = real(                                      &
         model_config_rec%clubb_alpha_corr, kind=core_rknd)
    clubb_params(:,iSkw_denom_coef) = real(                                      &
         model_config_rec%clubb_skw_denom_coef, kind=core_rknd)
    clubb_params(:,ic_K10) = real(                                      &
         model_config_rec%clubb_c_k10, kind=core_rknd)
    clubb_params(:,ic_K10h) = real(                                      &
         model_config_rec%clubb_c_k10h, kind=core_rknd)
    clubb_params(:,ithlp2_rad_coef) = real(                                      &
         model_config_rec%clubb_thlp2_rad_coef, kind=core_rknd)
    clubb_params(:,ithlp2_rad_cloud_frac_thresh) = real(                                      &
         model_config_rec%clubb_thlp2_rad_cloud_frac_thresh, kind=core_rknd)
    clubb_params(:,iup2_sfc_coef) = real(                                      &
         model_config_rec%clubb_up2_sfc_coef, kind=core_rknd)
    clubb_params(:,iSkw_max_mag) = real(                                      &
         model_config_rec%clubb_skw_max_mag, kind=core_rknd)
    clubb_params(:,iC_invrs_tau_bkgnd) = real(                                      &
         model_config_rec%clubb_c_invrs_tau_bkgnd, kind=core_rknd)
    clubb_params(:,iC_invrs_tau_sfc) = real(                                      &
         model_config_rec%clubb_c_invrs_tau_sfc, kind=core_rknd)
    clubb_params(:,iC_invrs_tau_shear) = real(                                      &
         model_config_rec%clubb_c_invrs_tau_shear, kind=core_rknd)
    clubb_params(:,iC_invrs_tau_N2) = real(                                      &
         model_config_rec%clubb_c_invrs_tau_n2, kind=core_rknd)
    clubb_params(:,iC_invrs_tau_N2_wp2) = real(                                      &
         model_config_rec%clubb_c_invrs_tau_n2_wp2, kind=core_rknd)
    clubb_params(:,iC_invrs_tau_N2_xp2) = real(                                      &
         model_config_rec%clubb_c_invrs_tau_n2_xp2, kind=core_rknd)
    clubb_params(:,iC_invrs_tau_N2_wpxp) = real(                                      &
         model_config_rec%clubb_c_invrs_tau_n2_wpxp, kind=core_rknd)
    clubb_params(:,iC_invrs_tau_N2_clear_wp3) = real(                                      &
         model_config_rec%clubb_c_invrs_tau_n2_clear_wp3, kind=core_rknd)
    clubb_params(:,iC_invrs_tau_wpxp_Ri) = real(                                      &
         model_config_rec%clubb_c_invrs_tau_wpxp_ri, kind=core_rknd)
    clubb_params(:,iC_invrs_tau_wpxp_N2_thresh) = real(                                      &
         model_config_rec%clubb_c_invrs_tau_wpxp_n2_thresh, kind=core_rknd)
    clubb_params(:,ixp3_coef_base) = real(                                      &
         model_config_rec%clubb_xp3_coef_base, kind=core_rknd)
    clubb_params(:,ixp3_coef_slope) = real(                                      &
         model_config_rec%clubb_xp3_coef_slope, kind=core_rknd)
    clubb_params(:,ialtitude_threshold) = real(                                      &
         model_config_rec%clubb_altitude_threshold, kind=core_rknd)
    clubb_params(:,irtp2_clip_coef) = real(                                      &
         model_config_rec%clubb_rtp2_clip_coef, kind=core_rknd)
    clubb_params(:,iCx_min) = real(                                      &
         model_config_rec%clubb_cx_min, kind=core_rknd)
    clubb_params(:,iCx_max) = real(                                      &
         model_config_rec%clubb_cx_max, kind=core_rknd)
    clubb_params(:,iRichardson_num_min) = real(                                      &
         model_config_rec%clubb_richardson_num_min, kind=core_rknd)
    clubb_params(:,iRichardson_num_max) = real(                                      &
         model_config_rec%clubb_richardson_num_max, kind=core_rknd)
    clubb_params(:,ia3_coef_min) = real(                                      &
         model_config_rec%clubb_a3_coef_min, kind=core_rknd)
    clubb_params(:,ia_const) = real(                                      &
         model_config_rec%clubb_a_const, kind=core_rknd)
    clubb_params(:,ibv_efold) = real(                                      &
         model_config_rec%clubb_bv_efold, kind=core_rknd)
    clubb_params(:,iwpxp_Ri_exp) = real(                                      &
         model_config_rec%clubb_wpxp_ri_exp, kind=core_rknd)
    clubb_params(:,iz_displace) = real(                                      &
         model_config_rec%clubb_z_displace, kind=core_rknd)

  end subroutine initialize_clubb_parameters

  subroutine initialize_clubb_config()

    implicit none

    character(len=512) :: message

    write(message,'(A,I0)') 'CLUBB: debug level = ', model_config_rec%clubb_debug_level
    call wrf_message(trim(message))
    call wrf_message('CLUBB: initializing configurable model flags from WRF namelist entries')
    call set_clubb_debug_level_api(model_config_rec%clubb_debug_level)

    call initialize_clubb_config_flags_type_api(                              &
         model_config_rec%clubb_iipdf_type, &
         model_config_rec%clubb_ipdf_call_placement, &
         model_config_rec%clubb_penta_solve_method, &
         model_config_rec%clubb_tridiag_solve_method, &
         model_config_rec%clubb_saturation_formula, &
         model_config_rec%clubb_grid_remap_method, &
         model_config_rec%clubb_grid_adapt_in_time_method, &
         model_config_rec%clubb_fill_holes_type, &
         model_config_rec%clubb_l_use_precip_frac, &
         model_config_rec%clubb_l_predict_upwp_vpwp, &
         model_config_rec%clubb_l_ho_nontrad_coriolis, &
         model_config_rec%clubb_l_ho_trad_coriolis, &
         model_config_rec%clubb_l_min_wp2_from_corr_wx, &
         model_config_rec%clubb_l_min_xp2_from_corr_wx, &
         model_config_rec%clubb_l_c2_cloud_frac, &
         model_config_rec%clubb_l_diffuse_rtm_and_thlm, &
         model_config_rec%clubb_l_stability_correct_kh_n2_zm, &
         model_config_rec%clubb_l_calc_thlp2_rad, &
         model_config_rec%clubb_l_upwind_xpyp_ta, &
         model_config_rec%clubb_l_upwind_xm_ma, &
         model_config_rec%clubb_l_uv_nudge, &
         model_config_rec%clubb_l_rtm_nudge, &
         model_config_rec%clubb_l_tke_aniso, &
         model_config_rec%clubb_l_vert_avg_closure, &
         model_config_rec%clubb_l_trapezoidal_rule_zt, &
         model_config_rec%clubb_l_trapezoidal_rule_zm, &
         model_config_rec%clubb_l_call_pdf_closure_twice, &
         model_config_rec%clubb_l_standard_term_ta, &
         model_config_rec%clubb_l_partial_upwind_wp3, &
         model_config_rec%clubb_l_godunov_upwind_wpxp_ta, &
         model_config_rec%clubb_l_godunov_upwind_xpyp_ta, &
         model_config_rec%clubb_l_use_cloud_cover, &
         model_config_rec%clubb_l_diagnose_correlations, &
         model_config_rec%clubb_l_calc_w_corr, &
         model_config_rec%clubb_l_const_nc_in_cloud, &
         model_config_rec%clubb_l_fix_w_chi_eta_correlations, &
         model_config_rec%clubb_l_stability_correct_tau_zm, &
         model_config_rec%clubb_l_damp_wp2_using_em, &
         model_config_rec%clubb_l_do_expldiff_rtm_thlm, &
         model_config_rec%clubb_l_lscale_plume_centered, &
         model_config_rec%clubb_l_diag_lscale_from_tau, &
         model_config_rec%clubb_l_use_c7_richardson, &
         model_config_rec%clubb_l_use_c11_richardson, &
         model_config_rec%clubb_l_use_shear_richardson, &
         model_config_rec%clubb_l_brunt_vaisala_freq_moist, &
         model_config_rec%clubb_l_use_thvm_in_bv_freq, &
         model_config_rec%clubb_l_rcm_supersat_adj, &
         model_config_rec%clubb_l_damp_wp3_skw_squared, &
         model_config_rec%clubb_l_prescribed_avg_deltaz, &
         model_config_rec%clubb_l_lmm_stepping, &
         model_config_rec%clubb_l_e3sm_config, &
         model_config_rec%clubb_l_vary_convect_depth, &
         model_config_rec%clubb_l_use_tke_in_wp3_pr_turb_term, &
         model_config_rec%clubb_l_use_tke_in_wp2_wp3_k_dfsn, &
         model_config_rec%clubb_l_use_wp3_lim_with_smth_heaviside, &
         model_config_rec%clubb_l_smooth_heaviside_tau_wpxp, &
         model_config_rec%clubb_l_modify_limiters_for_cnvg_test, &
         model_config_rec%clubb_l_enable_relaxed_clipping, &
         model_config_rec%clubb_l_linearize_pbl_winds, &
         model_config_rec%clubb_l_mono_flux_lim_thlm, &
         model_config_rec%clubb_l_mono_flux_lim_rtm, &
         model_config_rec%clubb_l_mono_flux_lim_um, &
         model_config_rec%clubb_l_mono_flux_lim_vm, &
         model_config_rec%clubb_l_mono_flux_lim_spikefix, &
         model_config_rec%clubb_l_host_applies_sfc_fluxes, &
         model_config_rec%clubb_l_wp2_fill_holes_tke, &
         model_config_rec%clubb_l_add_dycore_grid, &
         clubb_config_flags                                                   )

    if (model_config_rec%clubb_debug_level > 0) then
       call print_clubb_config_flags_api(6, clubb_config_flags)
    end if

  end subroutine initialize_clubb_config

  subroutine fatal_if_clubb_error(context, err_info)

    implicit none

    character(len=*), intent(in) :: context
    type(err_info_type), intent(in) :: err_info

    if (any(err_info%err_code == clubb_fatal_error)) then
       call wrf_error_fatal(trim(context)//': '//err_info%err_header_global)
    end if

  end subroutine fatal_if_clubb_error

  subroutine fatal_if_bad_column(i, j, thlm, rtm, um, vm, wp2, cloud_frac)

    implicit none

    integer, intent(in) :: i
    integer, intent(in) :: j
    real(kind=core_rknd), dimension(:), intent(in) :: thlm
    real(kind=core_rknd), dimension(:), intent(in) :: rtm
    real(kind=core_rknd), dimension(:), intent(in) :: um
    real(kind=core_rknd), dimension(:), intent(in) :: vm
    real(kind=core_rknd), dimension(:), intent(in) :: wp2
    real(kind=core_rknd), dimension(:), intent(in) :: cloud_frac

    character(len=256) :: message

    if (any(thlm /= thlm) .or. any(rtm /= rtm) .or. any(um /= um) .or.       &
        any(vm /= vm) .or. any(wp2 /= wp2) .or. any(cloud_frac /= cloud_frac)) then
       write(message,'(A,I0,A,I0)') 'CLUBB_bl_scheme: NaN in column i=', i, ' j=', j
       call wrf_error_fatal(trim(message))
    end if

    if (any(abs(thlm) > 1.0e5_core_rknd) .or. any(abs(rtm) > 1.0_core_rknd) .or. &
        any(abs(um) > 1.0e4_core_rknd) .or. any(abs(vm) > 1.0e4_core_rknd) .or.  &
        any(abs(wp2) > 1.0e6_core_rknd)) then
       write(message,'(A,I0,A,I0)') 'CLUBB_bl_scheme: unrealistic value in column i=', i, ' j=', j
       call wrf_error_fatal(trim(message))
    end if

    if (any(cloud_frac < -1.0e-6_core_rknd) .or. any(cloud_frac > 1.0_core_rknd + 1.0e-6_core_rknd)) then
       write(message,'(A,I0,A,I0)') 'CLUBB_bl_scheme: cloud fraction out of range in column i=', i, ' j=', j
       call wrf_error_fatal(trim(message))
    end if

  end subroutine fatal_if_bad_column

end module module_bl_clubb
