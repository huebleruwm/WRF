set( WRF_CLUBB_CORE_DIR ${CMAKE_CURRENT_SOURCE_DIR}/CLUBB_core )
set( WRF_CLUBB_WRF_DIR ${CMAKE_CURRENT_SOURCE_DIR}/WRF )

# CAM's CLUBB core still imports stats_netcdf in several core modules, even
# when CLUBBSTATS output is not enabled by the host model. Keep the file in the
# compile set for module consistency, but do not add any WRF stats plumbing here.
set( WRF_CLUBB_CORE_SOURCES
      ${WRF_CLUBB_CORE_DIR}/adg1_adg2_3d_luhar_pdf.F90
      ${WRF_CLUBB_CORE_DIR}/advance_clubb_core_module.F90
      ${WRF_CLUBB_CORE_DIR}/advance_helper_module.F90
      ${WRF_CLUBB_CORE_DIR}/advance_windm_edsclrm_module.F90
      ${WRF_CLUBB_CORE_DIR}/advance_wp2_wp3_module.F90
      ${WRF_CLUBB_CORE_DIR}/advance_xm_wpxp_module.F90
      ${WRF_CLUBB_CORE_DIR}/advance_xp2_xpyp_module.F90
      ${WRF_CLUBB_CORE_DIR}/advance_xp3_module.F90
      ${WRF_CLUBB_CORE_DIR}/array_index.F90
      ${WRF_CLUBB_CORE_DIR}/calc_pressure.F90
      ${WRF_CLUBB_CORE_DIR}/calc_roots.F90
      ${WRF_CLUBB_CORE_DIR}/calendar.F90
      ${WRF_CLUBB_CORE_DIR}/clip_explicit.F90
      ${WRF_CLUBB_CORE_DIR}/clubb_api_module.F90
      ${WRF_CLUBB_CORE_DIR}/clubb_precision.F90
      ${WRF_CLUBB_CORE_DIR}/code_timer_module.F90
      ${WRF_CLUBB_CORE_DIR}/constants_clubb.F90
      ${WRF_CLUBB_CORE_DIR}/corr_varnce_module.F90
      ${WRF_CLUBB_CORE_DIR}/diagnose_correlations_module.F90
      ${WRF_CLUBB_CORE_DIR}/diffusion.F90
      ${WRF_CLUBB_CORE_DIR}/endian.F90
      ${WRF_CLUBB_CORE_DIR}/error_code.F90
      ${WRF_CLUBB_CORE_DIR}/err_info_type_module.F90
      ${WRF_CLUBB_CORE_DIR}/file_functions.F90
      ${WRF_CLUBB_CORE_DIR}/fill_holes.F90
      ${WRF_CLUBB_CORE_DIR}/grid_class.F90
      ${WRF_CLUBB_CORE_DIR}/hydromet_pdf_parameter_module.F90
      ${WRF_CLUBB_CORE_DIR}/index_mapping.F90
      ${WRF_CLUBB_CORE_DIR}/interpolation.F90
      ${WRF_CLUBB_CORE_DIR}/lapack_interfaces.F90
      ${WRF_CLUBB_CORE_DIR}/lapack_wrap.F90
      ${WRF_CLUBB_CORE_DIR}/LY93_pdf.F90
      ${WRF_CLUBB_CORE_DIR}/matrix_operations.F90
      ${WRF_CLUBB_CORE_DIR}/matrix_solver_wrapper.F90
      ${WRF_CLUBB_CORE_DIR}/mean_adv.F90
      ${WRF_CLUBB_CORE_DIR}/mixing_length.F90
      ${WRF_CLUBB_CORE_DIR}/model_flags.F90
      ${WRF_CLUBB_CORE_DIR}/mono_flux_limiter.F90
      ${WRF_CLUBB_CORE_DIR}/Nc_Ncn_eqns.F90
      ${WRF_CLUBB_CORE_DIR}/new_hybrid_pdf.F90
      ${WRF_CLUBB_CORE_DIR}/new_hybrid_pdf_main.F90
      ${WRF_CLUBB_CORE_DIR}/new_pdf.F90
      ${WRF_CLUBB_CORE_DIR}/new_pdf_main.F90
      ${WRF_CLUBB_CORE_DIR}/stats_netcdf.F90
      ${WRF_CLUBB_CORE_DIR}/new_tsdadg_pdf.F90
      ${WRF_CLUBB_CORE_DIR}/numerical_check.F90
      ${WRF_CLUBB_CORE_DIR}/parameter_indices.F90
      ${WRF_CLUBB_CORE_DIR}/parameters_tunable.F90
      ${WRF_CLUBB_CORE_DIR}/pdf_closure_module.F90
      ${WRF_CLUBB_CORE_DIR}/pdf_parameter_module.F90
      ${WRF_CLUBB_CORE_DIR}/pdf_utilities.F90
      ${WRF_CLUBB_CORE_DIR}/penta_bicgstab_solver.F90
      ${WRF_CLUBB_CORE_DIR}/penta_lu_solver.F90
      ${WRF_CLUBB_CORE_DIR}/pos_definite_module.F90
      ${WRF_CLUBB_CORE_DIR}/precipitation_fraction.F90
      ${WRF_CLUBB_CORE_DIR}/saturation.F90
      ${WRF_CLUBB_CORE_DIR}/setup_clubb_pdf_params.F90
      ${WRF_CLUBB_CORE_DIR}/sfc_varnce_module.F90
      ${WRF_CLUBB_CORE_DIR}/sigma_sqd_w_module.F90
      ${WRF_CLUBB_CORE_DIR}/Skx_module.F90
      ${WRF_CLUBB_CORE_DIR}/sponge_layer_damping.F90
      ${WRF_CLUBB_CORE_DIR}/stats_clubb_utilities.F90
      ${WRF_CLUBB_CORE_DIR}/T_in_K_module.F90
      ${WRF_CLUBB_CORE_DIR}/tridiag_lu_solver.F90
      ${WRF_CLUBB_CORE_DIR}/turbulent_adv_pdf.F90
      ${WRF_CLUBB_CORE_DIR}/remapping_module.F90
      ${WRF_CLUBB_CORE_DIR}/grid_adaptation_module.F90
    )

set( WRF_CLUBB_WRAPPER_SOURCES
      ${WRF_CLUBB_WRF_DIR}/module_bl_clubb.F90
    )

find_package( LAPACK REQUIRED )

target_sources( ${PROJECT_NAME}_Core PRIVATE ${WRF_CLUBB_WRAPPER_SOURCES} ${WRF_CLUBB_CORE_SOURCES} )
target_include_directories( ${PROJECT_NAME}_Core PRIVATE ${WRF_CLUBB_CORE_DIR} )
target_compile_definitions( ${PROJECT_NAME}_Core PRIVATE CLUBB_REAL_TYPE=${RWORDSIZE} )

if ( TARGET LAPACK::LAPACK )
  target_link_libraries( ${PROJECT_NAME}_Core PRIVATE LAPACK::LAPACK )
else()
  target_link_libraries( ${PROJECT_NAME}_Core PRIVATE ${LAPACK_LIBRARIES} )
endif()
