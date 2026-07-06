# WRF CLUBB Source Area

This directory is the WRF-local staging area for the CLUBB port.

Current contents:

- `CLUBB_core/`: copied from `/home/guntherhuebler/Code/cam/src/physics/clubb/src/CLUBB_core`.
- `input/parameter_and_flag_configs/default/tunable_parameters.in`: copied from the old WRF-CLUBB test input.
- `input/parameter_and_flag_configs/default/configurable_model_flags.in`: copied from the old WRF-CLUBB test input.

This first import is compile-only. It does not add `bl_pbl_physics=25`, a WRF PBL adapter, Registry state, namelist options, SILHS, CLUBBSTATS output, CAM `clubb_mf`, or any runtime calls into CLUBB.

`CLUBB_core/CMakeLists.txt` is kept with the copied source for provenance, but WRF builds the core through `phys/clubb/CMakeLists.txt`.
