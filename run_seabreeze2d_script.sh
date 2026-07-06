#!/usr/bin/env bash
#
# Build and run a small 2D WRF idealized case for the CLUBB porting work.
#
# This script is the next step up from the single-column smoke test in
# run_script.sh. It uses WRF's EM_SEABREEZE2D_X idealized case, which is still
# cheap, self-contained, and does not need real meteorological input data, but it
# has horizontal structure: 202 points in x, 3 points in y, and 35 vertical
# levels. That makes it useful for testing physics-driver plumbing that should
# work across a horizontal domain, not just in one column.
#
# What this case represents:
#
# - A two-dimensional sea-breeze setup with land in the middle of the domain and
#   water on either side.
# - Periodic boundaries in x and y, with only three y points so the case behaves
#   like an x-z slice.
# - Surface fluxes, radiation, land-surface coupling, microphysics, and PBL
#   physics are active, so the run exercises more of the full WRF physics stack
#   than the SCM case.
# - It is not tuned as a scientific validation case. The bundled WRF README says
#   the default configuration produces a shallow sea breeze. For our purposes,
#   that is fine: this is an integration and early-garbage-detection case.
#
# What the script runs:
#
# 1. It initializes WRF submodules.
# 2. It loads the local GNU/netCDF-Fortran build environment that worked for the
#    SCM baseline.
# 3. It configures a serial CMake build for EM_SEABREEZE2D_X:
#      - ARW core
#      - basic nesting support
#      - no MPI
#      - no OpenMP
#      - no chemistry, KPP, hydro, CFBM, or CTSM
# 4. It applies the same generated-config cpp fix used by the SCM script:
#      /lib/cpp -> /usr/bin/cpp
# 5. It builds and installs WRF into INSTALL_DIR.
# 6. It copies the installed seabreeze case into two run directories and runs:
#      - default PBL: bl_pbl_physics = 1
#      - MYNN PBL:    bl_pbl_physics = 5
#
# Runtime is shortened from the bundled 12-hour case to 30 minutes by default,
# with 15-minute history output. That should create three history records:
# start, +15 minutes, and +30 minutes.
#
# What success means:
#
# - ideal completes and writes wrfinput_d01.
# - wrf reaches SUCCESS COMPLETE WRF.
# - wrfout_d01_2007-06-01_05:00:00 exists.
# - the output contains at least three Time records.
# - selected state variables are finite and within broad sanity bounds.
# - the MYNN run contains QKE, MYNN's twice-TKE state variable.
#
# What success does not mean:
#
# - It does not validate forecast skill or sea-breeze realism.
# - It does not test MPI, OpenMP, real-data preprocessing, nesting behavior, or
#   long-term numerical stability.
# - It does not test CLUBB yet. After CLUBB is wired in, this same case should be
#   one of the first namelist-level comparisons against MYNN.
#
# Optional overrides:
#
#   JOBS=8 RUN_MINUTES=60 HISTORY_INTERVAL=15 ./run_seabreeze2d_script.sh
#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${BUILD_DIR:-_build_seabreeze2d_baseline_gnu13_cpp}"
INSTALL_DIR="${INSTALL_DIR:-install_seabreeze2d_baseline_gnu13_cpp}"
JOBS="${JOBS:-4}"
RUN_MINUTES="${RUN_MINUTES:-360}"
HISTORY_INTERVAL="${HISTORY_INTERVAL:-15}"
MIN_HISTORY_TIMES="${MIN_HISTORY_TIMES:-3}"

cd "${ROOT_DIR}"

echo "==> Initializing WRF submodules"
git submodule update --init --recursive

echo "==> Loading build environment"
set +u
source /etc/profile.d/larson-group.sh
module load gcc/13.1.0 netcdf-fortran/4.5.3
set -u

echo "==> Configuring serial EM_SEABREEZE2D_X build"
./configure_new -p GNU -x \
  -d "${BUILD_DIR}" \
  -i "${ROOT_DIR}/${INSTALL_DIR}" \
  -- -DWRF_CORE=ARW \
     -DWRF_NESTING=BASIC \
     -DWRF_CASE=EM_SEABREEZE2D_X \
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

TEMPLATE_DIR="${ROOT_DIR}/${INSTALL_DIR}/test/em_seabreeze2d_x"
DEFAULT_DIR="${ROOT_DIR}/${INSTALL_DIR}/test/em_seabreeze2d_x_default_pbl"
MYNN_DIR="${ROOT_DIR}/${INSTALL_DIR}/test/em_seabreeze2d_x_mynn"
OUTPUT_NAME="wrfout_d01_2007-06-01_05:00:00"

set_namelist_value() {
  local file="$1"
  local key="$2"
  local value="$3"
  perl -0pi -e "s/(^\\s*${key}\\s*=\\s*)[^,\\n]*/\${1}${value}/m" "${file}"
}

prepare_case_dir() {
  local src="$1"
  local dest="$2"
  local pbl="$3"

  rm -rf "${dest}"
  cp -a "${src}" "${dest}"

  set_namelist_value "${dest}/namelist.input" run_days 0
  set_namelist_value "${dest}/namelist.input" run_hours 0
  set_namelist_value "${dest}/namelist.input" run_minutes "${RUN_MINUTES}"
  set_namelist_value "${dest}/namelist.input" run_seconds 0
  set_namelist_value "${dest}/namelist.input" history_interval "${HISTORY_INTERVAL}"
  set_namelist_value "${dest}/namelist.input" bl_pbl_physics "${pbl}"
}

run_case() {
  local dir="$1"
  local label="$2"

  echo "==> Running ${label}"
  (
    cd "${dir}"
    rm -f rsl.out.* rsl.error.* wrfinput_d01 wrfbdy_d01 wrfout_d01_* ideal.log wrf.log
    ./ideal > ideal.log 2>&1
    ./wrf > wrf.log 2>&1
  )
}

validate_case() {
  local dir="$1"
  local label="$2"
  local expected_pbl="$3"
  local require_qke="$4"
  local wrfout="${dir}/${OUTPUT_NAME}"

  echo "==> Validating ${label}"

  if [[ ! -f "${dir}/wrfinput_d01" ]]; then
    echo "ERROR: ${label} did not create wrfinput_d01" >&2
    return 1
  fi

  if [[ ! -f "${wrfout}" ]]; then
    echo "ERROR: ${label} did not create ${OUTPUT_NAME}" >&2
    return 1
  fi

  if ! grep -q "SUCCESS COMPLETE WRF" "${dir}/wrf.log" "${dir}"/rsl.out.* 2>/dev/null; then
    echo "ERROR: ${label} did not report SUCCESS COMPLETE WRF" >&2
    return 1
  fi

  if python3 -c 'import netCDF4, numpy' >/dev/null 2>&1; then
    python3 - "${wrfout}" "${label}" "${expected_pbl}" "${require_qke}" "${MIN_HISTORY_TIMES}" <<'PY'
import sys

import netCDF4
import numpy as np

path, label, expected_pbl, require_qke, min_times = sys.argv[1:]
expected_pbl = int(expected_pbl)
require_qke = require_qke == "yes"
min_times = int(min_times)

failures = []

with netCDF4.Dataset(path) as ds:
    ntimes = len(ds.dimensions["Time"]) if "Time" in ds.dimensions else 0
    if ntimes < min_times:
        failures.append(f"expected at least {min_times} Time records, found {ntimes}")

    if "BL_PBL_PHYSICS" in ds.ncattrs():
        actual_pbl = int(getattr(ds, "BL_PBL_PHYSICS"))
        if actual_pbl != expected_pbl:
            failures.append(f"BL_PBL_PHYSICS={actual_pbl}, expected {expected_pbl}")

    if require_qke and "QKE" not in ds.variables:
        failures.append("MYNN run is missing QKE")

    def flat(name):
        if name not in ds.variables:
            return None
        arr = np.ma.asarray(ds.variables[name][:])
        if np.ma.is_masked(arr):
            arr = arr.compressed()
        else:
            arr = np.asarray(arr).ravel()
        return np.asarray(arr, dtype=np.float64)

    def check_finite(name):
        arr = flat(name)
        if arr is None or arr.size == 0:
            return None
        if not np.all(np.isfinite(arr)):
            failures.append(f"{name} contains NaN or Inf")
        return arr

    for name in [
        "U", "V", "W", "T", "P", "PB", "PH", "PHB", "QVAPOR", "QCLOUD",
        "QRAIN", "QICE", "QSNOW", "QGRAUP", "T2", "TSK", "PBLH", "QKE",
    ]:
        check_finite(name)

    if "P" in ds.variables and "PB" in ds.variables:
        pressure = np.ma.asarray(ds.variables["P"][:]) + np.ma.asarray(ds.variables["PB"][:])
        pressure = np.asarray(np.ma.compressed(pressure), dtype=np.float64)
        if pressure.size and np.nanmin(pressure) <= 0.0:
            failures.append(f"P+PB has non-positive pressure: min={np.nanmin(pressure):.6g}")

    theta = flat("T")
    if theta is not None and theta.size:
        theta = theta + 300.0
        # WRF's T is perturbation potential temperature. In this case the
        # sounding reaches nearly 500 K near the 20 km model top, so this check
        # must be loose enough for normal upper-atmosphere stratification.
        if np.nanmin(theta) < 150.0 or np.nanmax(theta) > 650.0:
            failures.append(
                f"T+300 potential temperature outside broad sanity range 150-650 K: "
                f"min={np.nanmin(theta):.6g}, max={np.nanmax(theta):.6g}"
            )

    for name in ["QVAPOR", "QCLOUD", "QRAIN", "QICE", "QSNOW", "QGRAUP"]:
        arr = flat(name)
        if arr is None or arr.size == 0:
            continue
        if np.nanmin(arr) < -1.0e-8:
            failures.append(f"{name} has negative water below tolerance: min={np.nanmin(arr):.6g}")
        if np.nanmax(arr) > 0.1:
            failures.append(f"{name} exceeds broad water sanity bound 0.1 kg/kg: max={np.nanmax(arr):.6g}")

    for name, limit in [("U", 150.0), ("V", 150.0), ("W", 100.0)]:
        arr = flat(name)
        if arr is not None and arr.size and np.nanmax(np.abs(arr)) > limit:
            failures.append(f"{name} exceeds broad wind sanity bound {limit} m/s")

    pblh = flat("PBLH")
    if pblh is not None and pblh.size:
        if np.nanmin(pblh) < -1.0e-6 or np.nanmax(pblh) > 20000.0:
            failures.append(
                f"PBLH outside broad sanity range 0-20000 m: "
                f"min={np.nanmin(pblh):.6g}, max={np.nanmax(pblh):.6g}"
            )

    qke = flat("QKE")
    if qke is not None and qke.size:
        if np.nanmin(qke) < -1.0e-8 or np.nanmax(qke) > 100.0:
            failures.append(
                f"QKE outside broad sanity range 0-100 m2/s2: "
                f"min={np.nanmin(qke):.6g}, max={np.nanmax(qke):.6g}"
            )

    if "XLAND" in ds.variables:
        xland = flat("XLAND")
        if xland is not None and xland.size and np.nanmax(xland) - np.nanmin(xland) < 0.1:
            failures.append("XLAND does not show both land and water")

if failures:
    print(f"ERROR: {label} failed validation:")
    for failure in failures:
        print(f"  - {failure}")
    sys.exit(1)

print(f"{label}: validation passed")
PY
  else
    echo "WARNING: python3 netCDF4/numpy unavailable; using header-only checks for ${label}" >&2
    ncdump -h "${wrfout}" | grep Time | grep UNLIMITED | grep currently | grep -q "${MIN_HISTORY_TIMES}"
    ncdump -h "${wrfout}" | grep -q "BL_PBL_PHYSICS = ${expected_pbl}"
    if [[ "${require_qke}" == "yes" ]]; then
      ncdump -h "${wrfout}" | grep -q "QKE"
    fi
  fi
}

echo "==> Preparing default-PBL seabreeze case"
prepare_case_dir "${TEMPLATE_DIR}" "${DEFAULT_DIR}" 1

echo "==> Preparing MYNN seabreeze case"
prepare_case_dir "${TEMPLATE_DIR}" "${MYNN_DIR}" 5

run_case "${DEFAULT_DIR}" "default-PBL seabreeze case"
validate_case "${DEFAULT_DIR}" "default-PBL seabreeze case" 1 no

run_case "${MYNN_DIR}" "MYNN seabreeze case"
validate_case "${MYNN_DIR}" "MYNN seabreeze case" 5 yes

echo "==> Done"
echo "Default-PBL output: ${DEFAULT_DIR}/${OUTPUT_NAME}"
echo "MYNN output:        ${MYNN_DIR}/${OUTPUT_NAME}"
echo "Logs:"
echo "  ${DEFAULT_DIR}/ideal.log"
echo "  ${DEFAULT_DIR}/wrf.log"
echo "  ${MYNN_DIR}/ideal.log"
echo "  ${MYNN_DIR}/wrf.log"
