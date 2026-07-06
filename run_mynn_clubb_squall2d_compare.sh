#!/usr/bin/env bash
#
# Run the cheap cloud-producing squall/PBL smoke test twice, once with MYNN and
# once with CLUBB, then start the Dash viewer with both outputs loaded.
#
# Default behavior:
#   - MYNN run:  bl_pbl_physics = 5
#   - CLUBB run: bl_pbl_physics = 25
#   - 20 simulated minutes
#   - 1-minute history output
#   - dashboard on http://127.0.0.1:8061
#
# Useful overrides:
#   RUN_MINUTES=60 JOBS=8 ./run_mynn_clubb_squall2d_compare.sh
#   DASH_PORT=8062 OPEN_BROWSER=0 ./run_mynn_clubb_squall2d_compare.sh
#   CLUBB_DEBUG_LEVEL=1 ./run_mynn_clubb_squall2d_compare.sh
#
# The dashboard runs in the foreground. Stop it with Ctrl-C when done.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${ROOT_DIR}"

RUN_MINUTES="${RUN_MINUTES:-20}"
HISTORY_INTERVAL="${HISTORY_INTERVAL:-1}"
MIN_HISTORY_TIMES="${MIN_HISTORY_TIMES:-10}"
JOBS="${JOBS:-4}"
CLUBB_DEBUG_LEVEL="${CLUBB_DEBUG_LEVEL:-0}"
MYNN_LABEL="${MYNN_LABEL:-mynn_compare}"
CLUBB_LABEL="${CLUBB_LABEL:-clubb_compare}"
INSTALL_DIR="${INSTALL_DIR:-install_squall2d_cloud_gnu13_cpp}"
BUILD_DIR="${BUILD_DIR:-_build_squall2d_cloud_gnu13_cpp}"
DASH_HOST="${DASH_HOST:-127.0.0.1}"
DASH_PORT="${DASH_PORT:-8061}"
OPEN_BROWSER="${OPEN_BROWSER:-1}"
OUTPUT_NAME="wrfout_d01_0001-01-01_00:00:00"

run_case() {
  local label="$1"
  local pbl_scheme="$2"

  echo "==> Running ${label} comparison case with bl_pbl_physics=${pbl_scheme}"
  RUN_MINUTES="${RUN_MINUTES}" \
  HISTORY_INTERVAL="${HISTORY_INTERVAL}" \
  MIN_HISTORY_TIMES="${MIN_HISTORY_TIMES}" \
  JOBS="${JOBS}" \
  BUILD_DIR="${BUILD_DIR}" \
  INSTALL_DIR="${INSTALL_DIR}" \
  PBL_SCHEME="${pbl_scheme}" \
  LABEL="${label}" \
  CLUBB_DEBUG_LEVEL="${CLUBB_DEBUG_LEVEL}" \
    ./run_mynn_squall2d_cloud_script.sh
}

run_case "${MYNN_LABEL}" 5
run_case "${CLUBB_LABEL}" 25

MYNN_OUTPUT="${ROOT_DIR}/${INSTALL_DIR}/test/em_squall2d_x_${MYNN_LABEL}_cloud/${OUTPUT_NAME}"
CLUBB_OUTPUT="${ROOT_DIR}/${INSTALL_DIR}/test/em_squall2d_x_${CLUBB_LABEL}_cloud/${OUTPUT_NAME}"

if [[ ! -f "${MYNN_OUTPUT}" ]]; then
  echo "ERROR: missing MYNN output: ${MYNN_OUTPUT}" >&2
  exit 1
fi

if [[ ! -f "${CLUBB_OUTPUT}" ]]; then
  echo "ERROR: missing CLUBB output: ${CLUBB_OUTPUT}" >&2
  exit 1
fi

URL="http://${DASH_HOST}:${DASH_PORT}"

echo "==> Starting Dash viewer"
echo "MYNN output:  ${MYNN_OUTPUT}"
echo "CLUBB output: ${CLUBB_OUTPUT}"
echo "Dashboard:    ${URL}"

if [[ "${OPEN_BROWSER}" == "1" ]]; then
  if command -v xdg-open >/dev/null 2>&1; then
    (sleep 2; xdg-open "${URL}" >/dev/null 2>&1 || true) &
  elif command -v open >/dev/null 2>&1; then
    (sleep 2; open "${URL}" >/dev/null 2>&1 || true) &
  fi
fi

exec python3 wrf_squall_dashboard.py \
  --path "${MYNN_OUTPUT}" \
  --path "${CLUBB_OUTPUT}" \
  --host "${DASH_HOST}" \
  --port "${DASH_PORT}"
