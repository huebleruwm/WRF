# 06 Build And Compile Integration Report

## Current WRF Build Surface

WRF 4.8 uses CMake as a primary build surface:

- `phys/CMakeLists.txt:24` begins the physics source list.
- `phys/CMakeLists.txt:430-433` includes MYNN-EDMF paths, but the `phys/MYNN-EDMF` submodule is currently uninitialized in this checkout.

Legacy Makefile support still exists:

- `phys/Makefile:8` starts `MODULES`.
- Old WRF added `module_bl_clubb.o` first and then listed `clubb/*.o` and `silhs/*.o`.

## Old WRF Build Surface

Old WRF:

- Adds `module_bl_clubb.o` at the top of `phys/Makefile`.
- Adds `clubb/*.o` core objects.
- Adds `silhs/*.o` objects.
- Has `phys/clubb/CMakeLists.txt` with a `CLUBB_CORE_SOURCES` list and a `clubb_core_lib`.

Old CLUBB CMake links:

- LAPACK through `lapack_lib`.
- NetCDF Fortran if `USE_NetCDF`.
- OpenMP if enabled.
- GPTL if enabled.

## v1 Build Decision

Use CMake first. Keep legacy Makefile entries only if the target workflow still
requires classic `./compile` paths.

Recommended source layout:

```text
phys/module_bl_clubb.F
phys/clubb/<CLUBB_core sources>
```

Alternative:

```text
phys/CLUBB_core/<sources>
```

Pick one layout and keep it WRF-local; do not couple directly to the CAM tree.

Recommended concrete CMake shape:

- Add `phys/module_bl_clubb.F` to the main `target_sources(${PROJECT_NAME}_Core ...)` list near other `module_bl_*` files.
- Add `add_subdirectory(clubb)` from `phys/CMakeLists.txt`.
- In `phys/clubb/CMakeLists.txt`, add CLUBB core sources to
  `${PROJECT_NAME}_Core` or to a small object/static library linked into it.
- Add the CLUBB source directory to include paths so `USE clubb_api_module`
  resolves during dependency scanning.
- Link LAPACK and NetCDF Fortran only if the selected CLUBB source actually
  requires them after stats output is disabled.

## CLUBB Core Source Ordering

Start from the old `phys/clubb/CMakeLists.txt` source list or the CAM
`src/physics/clubb/src/CLUBB_core` list, then update after compile discovery.
The known old list includes:

`adg1_adg2_3d_luhar_pdf.F90`, `advance_clubb_core_module.F90`,
`advance_helper_module.F90`, `advance_windm_edsclrm_module.F90`,
`advance_wp2_wp3_module.F90`, `advance_xm_wpxp_module.F90`,
`advance_xp2_xpyp_module.F90`, `advance_xp3_module.F90`, `array_index.F90`,
`calc_pressure.F90`, `calc_roots.F90`, `calendar.F90`, `clip_explicit.F90`,
`clubb_api_module.F90`, `clubb_precision.F90`, `code_timer_module.F90`,
`constants_clubb.F90`, `corr_varnce_module.F90`,
`diagnose_correlations_module.F90`, `diffusion.F90`, `endian.F90`,
`error_code.F90`, `err_info_type_module.F90`, `file_functions.F90`,
`fill_holes.F90`, `grid_class.F90`, `hydromet_pdf_parameter_module.F90`,
`index_mapping.F90`, `interpolation.F90`, `lapack_interfaces.F90`,
`lapack_wrap.F90`, `LY93_pdf.F90`, `matrix_operations.F90`,
`matrix_solver_wrapper.F90`, `mean_adv.F90`, `mixing_length.F90`,
`model_flags.F90`, `mono_flux_limiter.F90`, `Nc_Ncn_eqns.F90`,
`new_hybrid_pdf.F90`, `new_hybrid_pdf_main.F90`, `new_pdf.F90`,
`new_pdf_main.F90`, `stats_netcdf.F90`, `new_tsdadg_pdf.F90`,
`numerical_check.F90`, `parameter_indices.F90`, `parameters_tunable.F90`,
`pdf_closure_module.F90`, `pdf_parameter_module.F90`, `pdf_utilities.F90`,
`penta_bicgstab_solver.F90`, `penta_lu_solver.F90`,
`pos_definite_module.F90`, `precipitation_fraction.F90`, `saturation.F90`,
`setup_clubb_pdf_params.F90`, `sfc_varnce_module.F90`,
`sigma_sqd_w_module.F90`, `Skx_module.F90`, `sponge_layer_damping.F90`,
`stats_clubb_utilities.F90`, `T_in_K_module.F90`, `tridiag_lu_solver.F90`,
`turbulent_adv_pdf.F90`, `remapping_module.F90`,
`grid_adaptation_module.F90`.

For v1, try to exclude or compile out stats file-output paths if that avoids
NetCDF coupling. If `stats_netcdf.F90` is required by module dependencies even
without CLUBBSTATS output, link NetCDF Fortran explicitly.

## Preprocessor Policy

Recommended:

- Prefer compiling CLUBB only when its package/source is enabled by the build,
  rather than sprinkling broad `#ifdef CLUBB` blocks through unrelated WRF
  code. Use `#ifdef CLUBB` only where WRF's existing build/dependency system
  needs it.
- Do not enable `SILHS`.
- Do not enable `CLUBBSTATS`.
- Avoid adding `TESTCASES` dependencies.

Registry policy: keep CLUBB Registry additions grouped together, ideally in a
dedicated include such as `Registry/registry.clubb`, because the old tree used
that pattern and it keeps the main Registry readable.

## Compile Risks

| Risk | Mitigation |
|---|---|
| Fortran module ordering | Use explicit CMake source list and build once early |
| CLUBB precision mismatch | Verify `core_rknd` matches WRF real kind or add conversions |
| LAPACK dependency | Reuse old CLUBB CMake linkage or WRF library conventions |
| NetCDF dependency from stats modules | Disable stats output or link NetCDF Fortran |
| OpenMP global state | Review old `threadprivate` usage before threaded tests |
| GPU/OpenACC remnants | Compile without GPU paths for v1 |
| MYNN submodule uninitialized | Not relevant to CLUBB compile, but initialize before deeper MYNN source comparison |
| Legacy Makefile divergence | Decide whether classic compile support is in v1 acceptance |

## Build Acceptance Sequence

1. CMake configure with CLUBB disabled or no package selected still works.
2. CMake configure with CLUBB sources included works.
3. Compile CLUBB core alone or as part of physics library.
4. Compile `module_bl_clubb.F`.
5. Compile `module_pbl_driver.F` and `module_physics_init.F` after adding imports/cases.
6. Link `ideal.exe` and `wrf.exe`.
7. Repeat with classic compile path only if required.

## Build Failure Triage Order

When the first compile fails, triage in this order:

1. missing module files or wrong source order.
2. precision/kind mismatch between WRF and CLUBB.
3. missing external libraries.
4. preprocessor symbol mismatch.
5. old stats/SILHS references that should have been pruned.
6. WRF driver signature mismatch.

This order avoids chasing WRF integration errors before the CLUBB core can
compile as a coherent source group.
