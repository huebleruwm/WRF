#!/usr/bin/env bash
#
# Build and run a cheap WRF idealized cloud-producing case.
#
# This script uses WRF's EM_SQUALL2D_X test case. It is a two-dimensional moist
# squall-line setup in an x-z slice: 202 grid points in x, 3 points in y, and 81
# vertical levels. It is still small enough for quick local debugging, but unlike
# the seabreeze smoke test it is designed to generate cloud condensate using
# Kessler microphysics.
#
# What this case is for:
#
# - Confirming that a WRF build can initialize and run a moist cloud-producing
#   idealized case.
# - Producing wrfout files with nonzero cloud fields for visualization and
#   post-processing checks.
# - Exercising microphysics and moist dynamics before we add CLUBB cloud outputs.
#
# What this case is not for:
#
# - It does not exercise the PBL driver; bl_pbl_physics is zero in this idealized
#   squall-line setup.
# - It is not a CLUBB-vs-MYNN comparison case.
# - It is not a forecast-skill or production-weather validation case.
#
# Default run:
#
# - 60 simulated minutes
# - 10-minute history interval
# - serial build, no MPI/OpenMP
# - output in install_squall2d_cloud_gnu13_cpp/test/em_squall2d_x_cloud/
#
# Success means:
#
# - ideal completes and writes wrfinput_d01.
# - wrf reaches SUCCESS COMPLETE WRF.
# - wrfout_d01_0001-01-01_00:00:00 exists.
# - the output contains the expected history records.
# - checked fields contain no NaN/Inf values.
 # - QRAIN/RAINNC are reported if rain water or accumulated surface rain appears.
# - CLDFRA is reported but not required; in this no-radiation Kessler idealized
#   case WRF can produce condensate while leaving CLDFRA at zero.
#
# Optional overrides:
#
#   JOBS=8 RUN_MINUTES=90 HISTORY_INTERVAL=5 ./run_cloud_squall2d_script.sh
#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${BUILD_DIR:-_build_squall2d_cloud_gnu13_cpp}"
INSTALL_DIR="${INSTALL_DIR:-install_squall2d_cloud_gnu13_cpp}"
JOBS="${JOBS:-4}"
RUN_MINUTES="${RUN_MINUTES:-60}"
HISTORY_INTERVAL="${HISTORY_INTERVAL:-1}"
MIN_HISTORY_TIMES="${MIN_HISTORY_TIMES:-7}"

cd "${ROOT_DIR}"

echo "==> Initializing WRF submodules"
git submodule update --init --recursive

echo "==> Loading build environment"
set +u
source /etc/profile.d/larson-group.sh
module load gcc/13.1.0 netcdf-fortran/4.5.3
set -u

echo "==> Configuring serial EM_SQUALL2D_X build"
./configure_new -p GNU -x \
  -d "${BUILD_DIR}" \
  -i "${ROOT_DIR}/${INSTALL_DIR}" \
  -- -DWRF_CORE=ARW \
     -DWRF_NESTING=BASIC \
     -DWRF_CASE=EM_SQUALL2D_X \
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

TEMPLATE_DIR="${ROOT_DIR}/${INSTALL_DIR}/test/em_squall2d_x"
RUN_DIR="${ROOT_DIR}/${INSTALL_DIR}/test/em_squall2d_x_cloud"
OUTPUT_NAME="wrfout_d01_0001-01-01_00:00:00"

set_namelist_value() {
  local file="$1"
  local key="$2"
  local value="$3"
  perl -0pi -e "s/(^\\s*${key}\\s*=\\s*)[^,\\n]*/\${1}${value}/m" "${file}"
}

echo "==> Preparing cloud-producing squall2d_x case"
rm -rf "${RUN_DIR}"
cp -a "${TEMPLATE_DIR}" "${RUN_DIR}"
set_namelist_value "${RUN_DIR}/namelist.input" run_days 0
set_namelist_value "${RUN_DIR}/namelist.input" run_hours 0
set_namelist_value "${RUN_DIR}/namelist.input" run_minutes "${RUN_MINUTES}"
set_namelist_value "${RUN_DIR}/namelist.input" run_seconds 0
set_namelist_value "${RUN_DIR}/namelist.input" history_interval "${HISTORY_INTERVAL}"

echo "==> Running squall2d_x cloud case"
(
  cd "${RUN_DIR}"
  rm -f rsl.out.* rsl.error.* wrfinput_d01 wrfbdy_d01 wrfout_d01_* ideal.log wrf.log
  ./ideal > ideal.log 2>&1
  ./wrf > wrf.log 2>&1
)

echo "==> Validating squall2d_x cloud output"
if [[ ! -f "${RUN_DIR}/wrfinput_d01" ]]; then
  echo "ERROR: ideal did not create wrfinput_d01" >&2
  exit 1
fi

if [[ ! -f "${RUN_DIR}/${OUTPUT_NAME}" ]]; then
  echo "ERROR: wrf did not create ${OUTPUT_NAME}" >&2
  exit 1
fi

if ! grep -q "SUCCESS COMPLETE WRF" "${RUN_DIR}/wrf.log" "${RUN_DIR}"/rsl.out.* 2>/dev/null; then
  echo "ERROR: wrf did not report SUCCESS COMPLETE WRF" >&2
  exit 1
fi

python3 - "${RUN_DIR}/${OUTPUT_NAME}" "${MIN_HISTORY_TIMES}" <<'PY'
import sys

import netCDF4
import numpy as np

path = sys.argv[1]
min_history_times = int(sys.argv[2])
failures = []

def as_array(ds, name):
    if name not in ds.variables:
        return None
    arr = np.ma.asarray(ds.variables[name][:])
    return np.asarray(arr.filled(np.nan) if np.ma.is_masked(arr) else arr, dtype=np.float64)

def stat_line(arr):
    finite = np.isfinite(arr)
    if not finite.any():
        return "no finite values"
    vals = arr[finite]
    return (
        f"min={np.nanmin(vals):.6g} max={np.nanmax(vals):.6g} "
        f"mean={np.nanmean(vals):.6g} std={np.nanstd(vals):.6g}"
    )

def time_strings(ds):
    chars = ds.variables["Times"][:]
    return [
        "".join(c.decode("ascii") if isinstance(c, bytes) else str(c) for c in row).strip()
        for row in chars
    ]

with netCDF4.Dataset(path) as ds:
    times = time_strings(ds)
    if len(times) < min_history_times:
        failures.append(f"expected at least {min_history_times} history records, found {len(times)}")

    expected_dims = {
        "west_east": 201,
        "south_north": 2,
        "bottom_top": 80,
    }
    for name, expected in expected_dims.items():
        if name not in ds.dimensions:
            failures.append(f"missing dimension {name}")
        elif len(ds.dimensions[name]) != expected:
            failures.append(f"{name}={len(ds.dimensions[name])}, expected {expected}")

    checked_names = [
        "U", "V", "W", "T", "P", "PB", "PH", "PHB", "QVAPOR", "QCLOUD",
        "QRAIN", "CLDFRA", "RAINNC",
    ]
    for name in checked_names:
        arr = as_array(ds, name)
        if arr is None:
            failures.append(f"missing variable {name}")
            continue
        if not np.all(np.isfinite(arr)):
            failures.append(f"{name} contains NaN or Inf")

    if "P" in ds.variables and "PB" in ds.variables:
        pressure = as_array(ds, "P") + as_array(ds, "PB")
        if np.nanmin(pressure) <= 0.0:
            failures.append(f"P+PB has non-positive pressure: min={np.nanmin(pressure):.6g}")

    theta = as_array(ds, "T")
    if theta is not None:
        theta = theta + 300.0
        if np.nanmin(theta) < 150.0 or np.nanmax(theta) > 650.0:
            failures.append(
                f"T+300 potential temperature outside broad sanity range 150-650 K: "
                f"min={np.nanmin(theta):.6g}, max={np.nanmax(theta):.6g}"
            )

    for name in ["QVAPOR", "QCLOUD", "QRAIN"]:
        arr = as_array(ds, name)
        if arr is None:
            continue
        if np.nanmin(arr) < -1.0e-8:
            failures.append(f"{name} has negative water below tolerance: min={np.nanmin(arr):.6g}")
        if np.nanmax(arr) > 0.2:
            failures.append(f"{name} exceeds broad water sanity bound 0.2 kg/kg: max={np.nanmax(arr):.6g}")

    qc = as_array(ds, "QCLOUD")
    cldfra = as_array(ds, "CLDFRA")
    qrain = as_array(ds, "QRAIN")
    rainnc = as_array(ds, "RAINNC")
    w = as_array(ds, "W")

    if qc is None or np.nanmax(qc) <= 1.0e-8:
        failures.append("QCLOUD never exceeds 1e-8 kg/kg")
    if w is not None and np.nanmax(np.abs(w)) <= 1.0:
        failures.append("vertical velocity never exceeds 1 m/s; convection appears too weak")

    print("Cloud case summary")
    print(f"  file: {path}")
    print(f"  times: {len(times)} records, first={times[0]}, last={times[-1]}")
    for name in ["QCLOUD", "CLDFRA", "QRAIN", "RAINNC", "W", "QVAPOR"]:
        arr = as_array(ds, name)
        if arr is None:
            continue
        print(f"  {name}: {stat_line(arr)}")

    if qc is not None:
        qcmax_by_time = np.nanmax(qc.reshape((qc.shape[0], -1)), axis=1)
        first_cloud = next((times[i] for i, val in enumerate(qcmax_by_time) if val > 1.0e-8), None)
        print(f"  first QCLOUD > 1e-8 kg/kg: {first_cloud}")

    if qrain is not None:
        qrain_max = float(np.nanmax(qrain))
        print(f"  rain-water produced: {'yes' if qrain_max > 1.0e-10 else 'no'}")

if failures:
    print("ERROR: cloud case failed validation:")
    for failure in failures:
        print(f"  - {failure}")
    sys.exit(1)
PY

echo "==> Done"
echo "Cloud output: ${RUN_DIR}/${OUTPUT_NAME}"
echo "Logs:"
echo "  ${RUN_DIR}/ideal.log"
echo "  ${RUN_DIR}/wrf.log"
