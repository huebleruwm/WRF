# Step 1 Baseline WRF Compile And SCM Smoke Results

## Result

Step 1 is complete. WRF 4.8 compiled with a serial `EM_SCM_XY` CMake configuration, and both a default-PBL SCM run and a MYNN SCM run completed for 10 simulated minutes.

## Submodules

The repo initially had uninitialized physics submodules. The required submodules were hydrated with:

```bash
git submodule update --init --recursive
```

This initialized, among others:

- `phys/MYNN-EDMF`
- `phys/MYNN-SFC`
- `phys/noahmp`
- `phys/physics_mmm`

## Build Environment

The default shell environment had C netCDF available through `/usr/bin/nc-config`, but no netCDF-Fortran `nf-config`. The successful build used the Larson module environment:

```bash
source /etc/profile.d/larson-group.sh
module load gcc/13.1.0 netcdf-fortran/4.5.3
```

Successful configure command:

```bash
./configure_new -p GNU -x -d _build_scm_baseline_gnu13_cpp -i "$PWD/install_scm_baseline_gnu13_cpp" -- -DWRF_CORE=ARW -DWRF_NESTING=BASIC -DWRF_CASE=EM_SCM_XY -DUSE_MPI=OFF -DUSE_OPENMP=OFF -DENABLE_CHEM=OFF -DENABLE_KPP=OFF -DENABLE_HYDRO=OFF -DENABLE_CFBM=OFF -DENABLE_CTSM=OFF
```

Successful build command:

```bash
./compile_new _build_scm_baseline_gnu13_cpp -j 4
```

Installed executables:

- `install_scm_baseline_gnu13_cpp/bin/ideal`
- `install_scm_baseline_gnu13_cpp/bin/wrf`

## Build Notes

The first CMake attempt with the default environment failed because netCDF-Fortran was not found.

The first GNU-13 build attempt failed because generated CMake rules invoked `/lib/cpp`, which does not exist on this machine. The generated build config was patched in the build tree only:

```cmake
set( CMAKE_C_PREPROCESSOR       "/usr/bin/cpp" )
```

Then CMake was regenerated against the same build directory. No tracked WRF source file was changed for this fix. If this build directory is recreated from scratch, the `/lib/cpp` fix will need to be repeated or fixed in the selected CMake arch configuration.

## Default-PBL SCM Smoke

Run directory:

```text
install_scm_baseline_gnu13_cpp/test/em_scm_xy
```

Installed-copy namelist edits:

- `run_hours = 0`
- `run_minutes = 10`
- `history_interval = 10`
- `bl_pbl_physics = 1`

Commands:

```bash
./ideal
./wrf
```

Result:

- `ideal` completed with `wrf: SUCCESS COMPLETE IDEAL INIT`.
- `wrf` completed with `wrf: SUCCESS COMPLETE WRF`.
- Output file: `wrfout_d01_1999-10-22_19:00:00`.
- The output file has `Time = UNLIMITED ; // (2 currently)`.
- Output times are `1999-10-22_19:00:00` and `1999-10-22_19:10:00`.
- Global attribute confirms `BL_PBL_PHYSICS = 1`.

Sanity scan:

```bash
ncdump -v T,QVAPOR,QCLOUD,P,PB,PBLH wrfout_d01_1999-10-22_19:00:00 | rg -i "\b(nan|inf|infinity)\b"
```

No actual NaN/Inf tokens were found.

## MYNN SCM Smoke

Run directory:

```text
install_scm_baseline_gnu13_cpp/test/em_scm_xy_mynn
```

This directory was copied from the installed SCM test directory so the default-PBL result remains intact.

Installed-copy namelist edits:

- `run_hours = 0`
- `run_minutes = 10`
- `history_interval = 10`
- `bl_pbl_physics = 5`
- `sf_sfclay_physics = 1` was left unchanged; WRF accepted this configuration for the SCM smoke.

Commands:

```bash
./ideal
./wrf
```

Result:

- `ideal` completed with `wrf: SUCCESS COMPLETE IDEAL INIT`.
- `wrf` completed with `wrf: SUCCESS COMPLETE WRF`.
- WRF emitted this MYNN warning: `MYNN is set to mix scalars, turning off scalar_pblmix`.
- Output file: `wrfout_d01_1999-10-22_19:00:00`.
- The output file has `Time = UNLIMITED ; // (2 currently)`.
- Global attribute confirms `BL_PBL_PHYSICS = 5`.
- The output contains `QKE(Time, bottom_top, south_north, west_east)`, confirming MYNN package state allocation/output was active.

Sanity scan:

```bash
ncdump -v T,QVAPOR,QCLOUD,P,PB,PBLH,QKE wrfout_d01_1999-10-22_19:00:00 | rg -i "\b(nan|inf|infinity)\b"
```

No actual NaN/Inf tokens were found.

## Current Limitations

- This validates serial CMake `EM_SCM_XY` only.
- MPI and OpenMP were intentionally disabled.
- The runtime commands were run directly without loading modules because the module shell attempted to start a dbus session in the sandbox. The installed binaries worked directly through their RPATHs.
- Serial runs did not produce `rsl.*` files; success/failure was observed from stdout and NetCDF outputs.
- Generated build/install artifacts are present locally and are not part of the WRF source port.
