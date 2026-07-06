#!/usr/bin/env bash
#
# Build and run a small cloud-producing WRF case with a configurable PBL scheme.
#
# This script is the first practical MYNN-now / CLUBB-later comparison harness
# for the CLUBB port. It starts from WRF's EM_SQUALL2D_X idealized moist
# squall-line test, then enables the MYNN surface layer and, by default, MYNN
# PBL:
#
#   sf_sfclay_physics = 5
#   sf_surface_physics = 1
#   bl_pbl_physics = 5
#
# The original squall test is useful because it quickly produces cloud water and
# rain through resolved x-z dynamics plus Kessler microphysics. By enabling MYNN
# here, this variant also exercises WRF's PBL driver, PBL tendency plumbing,
# surface flux inputs, MYNN package allocation, and MYNN prognostic turbulence
# state (`QKE`). The CLUBB port uses this same harness with
# `PBL_SCHEME=25 LABEL=clubb_active`; in that mode the validator now expects
# CLUBB's prognostic/diagnostic SGS fields to become nonzero, proving the
# `advance_clubb_core_api` path is active rather than just allocated.
#
# What this case is for:
#
# - A cheap technical baseline for WRF PBL-scheme comparison.
# - Confirming nonzero cloud/rain fields (`QCLOUD`, `QRAIN`, `RAINNC`).
# - Confirming nonzero MYNN/PBL fields (`QKE`, `PBLH`).
# - Confirming nonzero surface inputs needed by CLUBB-like schemes (`HFX`,
#   `QFX`, `UST`).
# - Catching obvious garbage: NaN/Inf, negative pressure, severe negative water,
#   cloud fraction outside [0,1], or wildly bad theta.
#
# What this case is not for:
#
# - It is not a canonical squall-line science configuration.
# - It is still a 2D x-z idealized case; `V` remains zero by construction.
# - It is not expected to prove MYNN and CLUBB should match closely.
# - It should be used as an early smoke/gross-sanity test, followed by a more
#   standard PBL case such as SCM or seabreeze once CLUBB is wired in.
#
# Default run:
#
# - 60 simulated minutes
# - 1-minute history interval
# - serial build, no MPI/OpenMP
# - output in install_squall2d_cloud_gnu13_cpp/test/em_squall2d_x_mynn_cloud/
#
# Optional overrides:
#
#   JOBS=8 RUN_MINUTES=30 HISTORY_INTERVAL=1 ./run_mynn_squall2d_cloud_script.sh
#
# Active CLUBB comparison example:
#
#   PBL_SCHEME=25 LABEL=clubb_active ./run_mynn_squall2d_cloud_script.sh
#
# CLUBB-specific configuration, used when `PBL_SCHEME=25`:
#
# - `CLUBB_DEBUG_LEVEL` is passed to CLUBB's debug-level API.
# - Individual CLUBB flags and tunable parameters are normal WRF `&physics`
#   namelist entries named `clubb_*`. Add them to `namelist.input` when you
#   want to override the Registry defaults.
#
# During the old no-op CLUBB plumbing checkpoint:
#
#   EXPECT_CLUBB_NOOP=1 PBL_SCHEME=25 LABEL=clubb_noop ./run_mynn_squall2d_cloud_script.sh
#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${BUILD_DIR:-_build_squall2d_cloud_gnu13_cpp}"
INSTALL_DIR="${INSTALL_DIR:-install_squall2d_cloud_gnu13_cpp}"
JOBS="${JOBS:-4}"
RUN_MINUTES="${RUN_MINUTES:-60}"
HISTORY_INTERVAL="${HISTORY_INTERVAL:-1}"
MIN_HISTORY_TIMES="${MIN_HISTORY_TIMES:-10}"
PBL_SCHEME="${PBL_SCHEME:-5}"
SFCLAY_SCHEME="${SFCLAY_SCHEME:-5}"
SURFACE_SCHEME="${SURFACE_SCHEME:-1}"
LABEL="${LABEL:-mynn}"
EXPECT_CLUBB_NOOP="${EXPECT_CLUBB_NOOP:-0}"
EXPECT_CLUBB_ACTIVE="${EXPECT_CLUBB_ACTIVE:-}"
CLUBB_DEBUG_LEVEL="${CLUBB_DEBUG_LEVEL:-0}"
if [[ -z "${EXPECT_CLUBB_ACTIVE}" ]]; then
  if [[ "${PBL_SCHEME}" == "25" && "${EXPECT_CLUBB_NOOP}" != "1" ]]; then
    EXPECT_CLUBB_ACTIVE=1
  else
    EXPECT_CLUBB_ACTIVE=0
  fi
fi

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
RUN_DIR="${ROOT_DIR}/${INSTALL_DIR}/test/em_squall2d_x_${LABEL}_cloud"
OUTPUT_NAME="wrfout_d01_0001-01-01_00:00:00"

set_namelist_value() {
  local file="$1"
  local key="$2"
  local value="$3"
  KEY="${key}" VALUE="${value}" perl -0pi -e 'BEGIN { $k=$ENV{KEY}; $v=$ENV{VALUE} } s/(^\s*\Q$k\E\s*=\s*)[^,\n]*/$1$v/m' "${file}"
}

set_or_append_physics_value() {
  local file="$1"
  local key="$2"
  local value="$3"
  if grep -Eq "^[[:space:]]*${key}[[:space:]]*=" "${file}"; then
    set_namelist_value "${file}" "${key}" "${value}"
  else
    KEY="${key}" VALUE="${value}" perl -0pi -e 'BEGIN { $k=$ENV{KEY}; $v=$ENV{VALUE} } s/(&physics[^\n]*\n)/$1 $k = $v,\n/m' "${file}"
  fi
}

echo "==> Preparing ${LABEL} squall2d_x cloud/PBL case"
rm -rf "${RUN_DIR}"
cp -a "${TEMPLATE_DIR}" "${RUN_DIR}"
set_namelist_value "${RUN_DIR}/namelist.input" run_days 0
set_namelist_value "${RUN_DIR}/namelist.input" run_hours 0
set_namelist_value "${RUN_DIR}/namelist.input" run_minutes "${RUN_MINUTES}"
set_namelist_value "${RUN_DIR}/namelist.input" run_seconds 0
set_namelist_value "${RUN_DIR}/namelist.input" history_interval "${HISTORY_INTERVAL}"
set_namelist_value "${RUN_DIR}/namelist.input" sf_sfclay_physics "${SFCLAY_SCHEME}"
set_namelist_value "${RUN_DIR}/namelist.input" sf_surface_physics "${SURFACE_SCHEME}"
set_namelist_value "${RUN_DIR}/namelist.input" bl_pbl_physics "${PBL_SCHEME}"
set_or_append_physics_value "${RUN_DIR}/namelist.input" clubb_debug_level "${CLUBB_DEBUG_LEVEL}"

echo "==> Running ${LABEL} squall2d_x cloud/PBL case"
(
  cd "${RUN_DIR}"
  rm -f rsl.out.* rsl.error.* wrfinput_d01 wrfbdy_d01 wrfout_d01_* ideal.log wrf.log
  ./ideal > ideal.log 2>&1
  ./wrf > wrf.log 2>&1
)

echo "==> Validating ${LABEL} squall2d_x cloud/PBL output"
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

python3 - "${RUN_DIR}/${OUTPUT_NAME}" "${MIN_HISTORY_TIMES}" "${PBL_SCHEME}" "${LABEL}" "${EXPECT_CLUBB_NOOP}" "${EXPECT_CLUBB_ACTIVE}" <<'PY'
import sys

import netCDF4
import numpy as np

path = sys.argv[1]
min_history_times = int(sys.argv[2])
pbl_scheme = int(sys.argv[3])
label = sys.argv[4]
expect_clubb_noop = sys.argv[5] == "1"
expect_clubb_active = sys.argv[6] == "1"
failures = []


def as_array(ds, name):
    var_name = name
    if var_name not in ds.variables and name.upper() in ds.variables:
        var_name = name.upper()
    if var_name not in ds.variables and name.lower() in ds.variables:
        var_name = name.lower()
    if var_name not in ds.variables:
        return None
    arr = np.ma.asarray(ds.variables[var_name][:])
    return np.asarray(arr.filled(np.nan) if np.ma.is_masked(arr) else arr, dtype=np.float64)


def stat_line(arr):
    finite = np.isfinite(arr)
    if not finite.any():
        return "no finite values"
    vals = arr[finite]
    nonzero = np.count_nonzero(np.abs(vals) > 1.0e-12) / vals.size
    return (
        f"min={np.nanmin(vals):.6g} max={np.nanmax(vals):.6g} "
        f"mean={np.nanmean(vals):.6g} std={np.nanstd(vals):.6g} "
        f"nonzero_frac={nonzero:.3f}"
    )


def time_strings(ds):
    chars = ds.variables["Times"][:]
    return [
        "".join(c.decode("ascii") if isinstance(c, bytes) else str(c) for c in row).strip()
        for row in chars
    ]


def require_present(ds, name):
    arr = as_array(ds, name)
    if arr is None:
        failures.append(f"missing variable {name}")
        return None
    if not np.all(np.isfinite(arr)):
        failures.append(f"{name} contains NaN or Inf")
    return arr


with netCDF4.Dataset(path) as ds:
    times = time_strings(ds)
    if len(times) < min_history_times:
        failures.append(f"expected at least {min_history_times} history records, found {len(times)}")

    actual_pbl = int(getattr(ds, "BL_PBL_PHYSICS", -999))
    if actual_pbl != pbl_scheme:
        failures.append(f"BL_PBL_PHYSICS={actual_pbl}, expected {pbl_scheme}")

    checked_names = [
        "U", "V", "W", "T", "P", "PB", "PH", "PHB", "QVAPOR", "QCLOUD",
        "QRAIN", "CLDFRA", "RAINNC", "HFX", "QFX", "UST", "PBLH",
    ]
    for name in checked_names:
        require_present(ds, name)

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

    cldfra = as_array(ds, "CLDFRA")
    if cldfra is not None:
        if np.nanmin(cldfra) < -1.0e-6 or np.nanmax(cldfra) > 1.0 + 1.0e-6:
            failures.append(
                f"CLDFRA outside [0,1]: min={np.nanmin(cldfra):.6g}, max={np.nanmax(cldfra):.6g}"
            )

    hfx = as_array(ds, "HFX")
    qfx = as_array(ds, "QFX")
    ust = as_array(ds, "UST")
    pblh = as_array(ds, "PBLH")
    qc = as_array(ds, "QCLOUD")
    qr = as_array(ds, "QRAIN")
    rainnc = as_array(ds, "RAINNC")
    w = as_array(ds, "W")

    if hfx is not None and np.nanmax(np.abs(hfx)) <= 1.0e-6:
        failures.append("HFX stayed zero; surface heat coupling does not appear active")
    if qfx is not None and np.nanmax(np.abs(qfx)) <= 1.0e-10:
        failures.append("QFX stayed zero; surface moisture coupling does not appear active")
    if ust is not None and np.nanmax(ust) <= 1.0e-4:
        failures.append("UST stayed near zero; surface stress does not appear active")
    if pbl_scheme in (5, 25) and pblh is not None and np.nanmax(pblh) <= 1.0:
        failures.append("PBLH never exceeds 1 m; PBL scheme does not appear active")
    if qc is None or np.nanmax(qc) <= 1.0e-8:
        failures.append("QCLOUD never exceeds 1e-8 kg/kg")
    if qr is None or np.nanmax(qr) <= 1.0e-8:
        failures.append("QRAIN never exceeds 1e-8 kg/kg")
    if rainnc is None or np.nanmax(rainnc) <= 1.0e-8:
        failures.append("RAINNC never exceeds 1e-8 mm")
    if w is not None and np.nanmax(np.abs(w)) <= 1.0:
        failures.append("vertical velocity never exceeds 1 m/s; moist dynamics appear too weak")

    if pbl_scheme == 5:
        qke = require_present(ds, "QKE")
        if qke is not None and np.nanmax(qke) <= 1.0e-8:
            failures.append("QKE is present but stayed near zero; MYNN state does not appear active")

    clubb_names = [
        "wpthlp_sgs", "wprtp_sgs", "wp2_sgs", "wp3_sgs", "rtp2_sgs",
        "thlp2_sgs", "rtpthlp_sgs", "upwp_sgs", "vpwp_sgs", "up2_sgs",
        "vp2_sgs", "rcm_CLUBB", "cf_CLUBB",
    ]
    if pbl_scheme == 25:
        for name in clubb_names:
            arr = require_present(ds, name)
            if arr is not None and expect_clubb_noop and np.nanmax(np.abs(arr)) > 1.0e-12:
                failures.append(
                    f"{name} is nonzero in expected no-op CLUBB run: "
                    f"max_abs={np.nanmax(np.abs(arr)):.6g}"
                )
        if expect_clubb_active:
            for name, threshold in [
                ("wp2_sgs", 1.0e-8),
                ("thlp2_sgs", 1.0e-8),
                ("wpthlp_sgs", 1.0e-8),
                ("wprtp_sgs", 1.0e-10),
                ("up2_sgs", 1.0e-8),
                ("vp2_sgs", 1.0e-8),
                ("rcm_CLUBB", 1.0e-8),
                ("cf_CLUBB", 1.0e-8),
            ]:
                arr = as_array(ds, name)
                if arr is not None and np.nanmax(np.abs(arr)) <= threshold:
                    failures.append(
                        f"{name} never exceeds {threshold:g}; active CLUBB output appears inactive"
                    )

    print(f"{label} squall cloud/PBL case summary")
    print(f"  file: {path}")
    print(f"  times: {len(times)} records, first={times[0]}, last={times[-1]}")
    print(f"  BL_PBL_PHYSICS: {actual_pbl}")
    summary_names = ["QCLOUD", "CLDFRA", "QRAIN", "RAINNC", "W", "QVAPOR", "HFX", "QFX", "UST", "PBLH", "QKE"]
    if pbl_scheme == 25:
        summary_names.extend(clubb_names)
    for name in summary_names:
        arr = as_array(ds, name)
        if arr is None:
            continue
        print(f"  {name}: {stat_line(arr)}")

    for name, threshold in [
        ("QCLOUD", 1.0e-8),
        ("QRAIN", 1.0e-8),
        ("RAINNC", 1.0e-8),
        ("QKE", 1.0e-8),
        ("PBLH", 1.0),
    ]:
        arr = as_array(ds, name)
        if arr is None:
            continue
        max_by_time = np.nanmax(np.abs(arr.reshape((arr.shape[0], -1))), axis=1)
        first = next((times[i] for i, val in enumerate(max_by_time) if val > threshold), None)
        print(f"  first {name} > {threshold:g}: {first}")

if failures:
    print(f"ERROR: {label} squall cloud/PBL case failed validation:")
    for failure in failures:
        print(f"  - {failure}")
    sys.exit(1)
PY

echo "==> Done"
echo "Output: ${RUN_DIR}/${OUTPUT_NAME}"
echo "Logs:"
echo "  ${RUN_DIR}/ideal.log"
echo "  ${RUN_DIR}/wrf.log"
