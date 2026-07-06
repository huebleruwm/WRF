#!/usr/bin/env bash
#
# Build and run a cheap WRF 4.8 smoke test for the CLUBB porting work.
#
# This script does not run a full weather forecast or a production climate case.
# It builds WRF's ARW dynamical core for the idealized single-column model test
# named EM_SCM_XY, then runs two very short 10-minute simulations. The goal is
# to prove that the local WRF checkout, physics submodules, compiler, netCDF
# libraries, ideal initialization path, PBL driver path, and NetCDF output path
# are basically working before any CLUBB code is added.
#
# What EM_SCM_XY is:
#
# - WRF is normally a three-dimensional mesoscale atmospheric model, but this
#   case uses a tiny idealized domain to behave like a single-column model.
# - The horizontal grid is only a small periodic stencil, so the run is cheap.
# - The model state comes from idealized input files in the test directory,
#   including an input sounding, simple soil data, and force_ideal.nc.
# - This is useful for interface/debug work because it exercises the physics
#   calling sequence without needing real meteorological input data.
#
# What the script runs:
#
# 1. It initializes WRF's git submodules. This matters because several physics
#    implementations, including MYNN, Noah-MP, and shared MMM physics, live in
#    submodules rather than directly in the top-level checkout.
# 2. It loads the local GNU/netCDF-Fortran build environment that worked on this
#    machine.
# 3. It configures a serial CMake build:
#      - ARW core
#      - basic nesting support
#      - EM_SCM_XY idealized case
#      - no MPI
#      - no OpenMP
#      - no chemistry, KPP, hydro, CFBM, or CTSM
# 4. It applies a local generated-config fix from /lib/cpp to /usr/bin/cpp.
#    This is not a WRF source edit; it only fixes the generated build config for
#    this machine.
# 5. It builds and installs WRF into INSTALL_DIR.
# 6. It runs the installed SCM case twice:
#      - default PBL: bl_pbl_physics = 1
#      - MYNN PBL:    bl_pbl_physics = 5
#
# Why MYNN is included:
#
# MYNN is WRF's closest native analog for the kind of boundary-layer/turbulence
# plumbing CLUBB will need. A successful MYNN run confirms that WRF's current
# PBL scheme selection, MYNN Registry allocation, PBL driver call path, tendency
# handling, and MYNN state output are usable in this checkout.
#
# What success means:
#
# - ./ideal completes and writes wrfinput_d01.
# - ./wrf completes 10 simulated minutes.
# - wrfout_d01_1999-10-22_19:00:00 exists and contains two time records:
#   1999-10-22_19:00:00 and 1999-10-22_19:10:00.
# - The MYNN output contains QKE, which is MYNN's twice-TKE state variable.
#
# What success does not mean:
#
# - It does not validate forecast skill or physics realism.
# - It does not test MPI, OpenMP, real-data preprocessing, nesting behavior, or
#   long-term numerical stability.
# - It does not test CLUBB yet. It only gives us a clean baseline before the
#   CLUBB integration starts.
#
# Optional overrides:
#
#   JOBS=8 BUILD_DIR=_build_scm INSTALL_DIR=install_scm ./run_script.sh
#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${BUILD_DIR:-_build_scm_baseline_gnu13_cpp}"
INSTALL_DIR="${INSTALL_DIR:-install_scm_baseline_gnu13_cpp}"
JOBS="${JOBS:-4}"

cd "${ROOT_DIR}"

echo "==> Initializing WRF submodules"
git submodule update --init --recursive

echo "==> Loading build environment"
set +u
source /etc/profile.d/larson-group.sh
module load gcc/13.1.0 netcdf-fortran/4.5.3
set -u

echo "==> Configuring serial EM_SCM_XY build"
./configure_new -p GNU -x \
  -d "${BUILD_DIR}" \
  -i "${ROOT_DIR}/${INSTALL_DIR}" \
  -- -DWRF_CORE=ARW \
     -DWRF_NESTING=BASIC \
     -DWRF_CASE=EM_SCM_XY \
     -DUSE_MPI=OFF \
     -DUSE_OPENMP=OFF \
     -DENABLE_CHEM=OFF \
     -DENABLE_KPP=OFF \
     -DENABLE_HYDRO=OFF \
     -DENABLE_CFBM=OFF \
     -DENABLE_CTSM=OFF

echo "==> Applying local cpp path fix in generated CMake config"
perl -0pi -e 's#/lib/cpp#/usr/bin/cpp#g' "${BUILD_DIR}/wrf_config.cmake"

echo "==> Regenerating CMake build files"
cmake -S . \
  -B "${BUILD_DIR}" \
  -DCMAKE_INSTALL_PREFIX="${ROOT_DIR}/${INSTALL_DIR}" \
  -DCMAKE_TOOLCHAIN_FILE="${ROOT_DIR}/${BUILD_DIR}/wrf_config.cmake"

echo "==> Building WRF"
./compile_new "${BUILD_DIR}" -j "${JOBS}"

SCM_DIR="${ROOT_DIR}/${INSTALL_DIR}/test/em_scm_xy"
MYNN_DIR="${ROOT_DIR}/${INSTALL_DIR}/test/em_scm_xy_mynn"

set_namelist_value() {
  local file="$1"
  local key="$2"
  local value="$3"
  perl -0pi -e "s/(^\\s*${key}\\s*=\\s*)[^,\\n]*/\${1}${value}/m" "${file}"
}

echo "==> Preparing default-PBL SCM smoke case"
set_namelist_value "${SCM_DIR}/namelist.input" run_hours 0
set_namelist_value "${SCM_DIR}/namelist.input" run_minutes 10
set_namelist_value "${SCM_DIR}/namelist.input" history_interval 10
set_namelist_value "${SCM_DIR}/namelist.input" bl_pbl_physics 1

echo "==> Running default-PBL SCM smoke case"
(
  cd "${SCM_DIR}"
  ./ideal
  ./wrf
)

echo "==> Preparing MYNN SCM smoke case"
rm -rf "${MYNN_DIR}"
cp -a "${SCM_DIR}" "${MYNN_DIR}"
set_namelist_value "${MYNN_DIR}/namelist.input" bl_pbl_physics 5

echo "==> Running MYNN SCM smoke case"
(
  cd "${MYNN_DIR}"
  ./ideal
  ./wrf
)

echo "==> Done"
echo "Default-PBL output: ${SCM_DIR}/wrfout_d01_1999-10-22_19:00:00"
echo "MYNN output:        ${MYNN_DIR}/wrfout_d01_1999-10-22_19:00:00"
