#!/bin/bash
# Sanity test: gst-va and gst-msdk H264/H265 encode & decode
set -euo pipefail

DEVICE="${DEVICE:-/dev/dri/renderD128}"
NUM_FRAMES="${NUM_FRAMES:-30}"
WIDTH=1280
HEIGHT=720

export LIBVA_DRIVER_NAME=iHD
export LIBVA_DRIVERS_PATH=/usr/lib/x86_64-linux-gnu/dri

PASS=0
FAIL=0
SKIP=0
RESULTS=()

run_test() {
    local name="$1"; shift
    local pipeline="$*"
    printf "%-55s" "  [${name}]"
    local out
    if out=$(GST_LAUNCH_TIMEOUT=30 gst-launch-1.0 -q ${pipeline} 2>&1); then
        echo "PASS"
        RESULTS+=("PASS  ${name}")
        ((PASS++)) || true
    else
        local exit_code=$?
        # Distinguish "element not found / feature not available" from a real failure
        if echo "${out}" | grep -qi "no element\|not negotiated\|not available\|Could not load\|no such element"; then
            echo "SKIP (element/feature unavailable)"
            RESULTS+=("SKIP  ${name}")
            ((SKIP++)) || true
        else
            echo "FAIL (exit ${exit_code})"
            echo "      >> $(echo "${out}" | grep -i "error\|warning" | head -3)"
            RESULTS+=("FAIL  ${name}")
            ((FAIL++)) || true
        fi
    fi
}

src_nv12="videotestsrc num-buffers=${NUM_FRAMES} ! videoconvert ! video/x-raw,format=NV12,width=${WIDTH},height=${HEIGHT},framerate=30/1"

echo "======================================================="
echo " GStreamer VA + MSDK Sanity: H264 / H265 Encode+Decode"
echo " Device : ${DEVICE}"
echo " Driver : ${LIBVA_DRIVER_NAME}"
echo " Frames : ${NUM_FRAMES} @ ${WIDTH}x${HEIGHT}"
echo "======================================================="

# ---- gst-va -------------------------------------------------------
echo ""
echo "[ gst-va ]"

run_test "va  H264 encode-only" \
    "${src_nv12} ! vah264enc device-path=${DEVICE} ! fakesink sync=false"

run_test "va  H264 decode-only (via encode)" \
    "${src_nv12} ! vah264enc device-path=${DEVICE} ! h264parse ! vah264dec device-path=${DEVICE} ! fakesink sync=false"

run_test "va  H265 encode-only" \
    "${src_nv12} ! vah265enc device-path=${DEVICE} ! fakesink sync=false"

run_test "va  H265 decode-only (via encode)" \
    "${src_nv12} ! vah265enc device-path=${DEVICE} ! h265parse ! vah265dec device-path=${DEVICE} ! fakesink sync=false"

# ---- gst-msdk -----------------------------------------------------
echo ""
echo "[ gst-msdk ]"

run_test "msdk H264 encode-only" \
    "${src_nv12} ! msdkh264enc hardware=true ! fakesink sync=false"

run_test "msdk H264 decode-only (via encode)" \
    "${src_nv12} ! msdkh264enc hardware=true ! h264parse ! msdkh264dec hardware=true ! fakesink sync=false"

run_test "msdk H265 encode-only" \
    "${src_nv12} ! msdkh265enc hardware=true ! fakesink sync=false"

run_test "msdk H265 decode-only (via encode)" \
    "${src_nv12} ! msdkh265enc hardware=true ! h265parse ! msdkh265dec hardware=true ! fakesink sync=false"

# ---- Summary ------------------------------------------------------
echo ""
echo "======================================================="
echo " Results"
echo "======================================================="
for r in "${RESULTS[@]}"; do echo "  ${r}"; done
echo ""
echo "  PASS: ${PASS}  FAIL: ${FAIL}  SKIP: ${SKIP}"
echo "======================================================="

[[ ${FAIL} -eq 0 ]]
