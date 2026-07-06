# WRF-CLUBB Port Research Packet

This directory contains the decision packet for a pruned CLUBB port into WRF
4.8.0. The reports use:

- current target WRF: `/home/guntherhuebler/Code/WRF`
- old WRF-CLUBB reference: `/home/guntherhuebler/Code/wrf/WRF`
- CAM CLUBB reference: `/home/guntherhuebler/Code/cam`

Recommended reading order:

1. `01_source_inventory.md`
2. `02_variable_mapping.md` and `02_variable_mapping.csv`
   - `02_registry_field_classification.csv` is the implementation checklist for
     old WRF-CLUBB Registry fields.
3. `04_wrf_integration_surface.md`
4. `03_core_interface.md`
5. `05_namelist_initialization.md`
6. `06_build_compile.md`
7. `07_test_plan.md`
8. `08_synthesis.md`
9. `09_implementation_plan.md`
10. `10_step1_baseline_results.md`
11. `11_mynn_wiring_checklist.md`
12. `12_step3_clubb_core_import.md`
13. `13_step4_wrf_noop_plumbing.md`
14. `14_step5_minimal_clubb_adapter.md`

Primary recommendation: proceed with a minimal CLUBB PBL option, not a direct
merge of old WRF-CLUBB. Use old WRF for WRF-specific mappings, CAM for modern
CLUBB interface patterns, and MYNN as the WRF-native comparison path.
