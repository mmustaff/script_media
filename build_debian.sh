#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="${LOG_DIR:-"${SCRIPT_DIR}/logs"}"
mkdir -p "${LOG_DIR}"
LOG_FILE="${LOG_DIR}/build_debian_$(date +%Y%m%d_%H%M%S).log"

# Log both commands and their output.
exec > >(tee -a "${LOG_FILE}") 2>&1
echo "Logging to: ${LOG_FILE}"
echo "Started: $(date -Is)"
echo "PWD: $(pwd)"
echo "Args: $*"

export PS4='+ $(date "+%F %T") ${BASH_SOURCE##*/}:${LINENO}: '
set -x

trap 'status=$?; set +x; echo "Finished: $(date -Is)"; echo "Exit status: ${status}"' EXIT

preflight_check_gstreamer_versions() {
    # Only run if this source tree looks like a GStreamer module build.
    local control_file="$1"
    local changelog_file="$2"

    if [[ ! -f "${control_file}" || ! -f "${changelog_file}" ]]; then
        return 0
    fi

    if ! grep -Eqi '(^|\s)(gstreamer1\.0|libgstreamer|gstreamer-plugins)(\s|,|\)|$)' "${control_file}"; then
        return 0
    fi

    # Skip when building gstreamer core itself — it is the package being replaced, not a dependency.
    if grep -qi '^Source:[[:space:]]*gstreamer1\.0[[:space:]]*$' "${control_file}"; then
        return 0
    fi

    if ! command -v pkg-config >/dev/null 2>&1; then
        echo "WARNING: pkg-config not found; skipping GStreamer version preflight check" >&2
        return 0
    fi

    local src_version upstream_version expected_mm gst_mm gst_video_mm
    if command -v dpkg-parsechangelog >/dev/null 2>&1; then
        src_version="$(dpkg-parsechangelog -l"${changelog_file}" -SVersion 2>/dev/null || true)"
    else
        src_version="$(head -n 1 "${changelog_file}" | sed -nE 's/^[^(]+\(([^)]+)\).*/\1/p')"
    fi

    upstream_version="${src_version%%-*}"
    expected_mm="$(echo "${upstream_version}" | awk -F. '{print $1"."$2}')"

    gst_mm="$(pkg-config --modversion gstreamer-1.0 2>/dev/null | awk -F. '{print $1"."$2}')"
    gst_video_mm="$(pkg-config --modversion gstreamer-video-1.0 2>/dev/null | awk -F. '{print $1"."$2}')"

    if [[ -n "${expected_mm}" && -n "${gst_mm}" && "${expected_mm}" != "${gst_mm}" ]]; then
        echo "ERROR: GStreamer version mismatch." >&2
        echo "  Source package version: ${src_version} (expected GStreamer ${expected_mm}.x)" >&2
        echo "  Installed via pkg-config: gstreamer-1.0=${gst_mm}.x gstreamer-video-1.0=${gst_video_mm:-unknown}.x" >&2
        echo "This typically happens when core/base dev packages are a different minor version than the module you are building." >&2
        echo "Fix options:" >&2
        echo "  - Align installed dev packages to ${expected_mm}.x (may require downgrades), OR" >&2
        echo "  - Build in a clean chroot/container with matching repos, OR" >&2
        echo "  - Build a matching source version for the installed GStreamer (${gst_mm}.x)." >&2
        return 1
    fi
}

install_build_deps_no_downgrades() {
    local control_file="$1"
    local apt_tool=(
        apt-get
        -o Debug::pkgProblemResolver=yes
        --no-install-recommends
        -o APT::Get::allow-downgrades=false
    )

    (
        set -euo pipefail
        local tmpdir deb_pkg build_deps_package sim_out
        tmpdir="$(mktemp -d)"
        trap 'rm -rf "${tmpdir}"' EXIT

        # Build the *-build-deps*.deb in a temp dir (no root required).
        cd "${tmpdir}"
        mk-build-deps --tool "${apt_tool[*]}" "${control_file}"
        deb_pkg="$(ls -1 "${tmpdir}"/*build-deps*.deb 2>/dev/null | head -n 1)"
        if [[ -z "${deb_pkg}" ]]; then
            echo "ERROR: mk-build-deps did not produce a *build-deps*.deb in ${tmpdir}" >&2
            exit 1
        fi

        build_deps_package="$(dpkg-deb -f "${deb_pkg}" Package)"
        if dpkg-query -W -f='${db:Status-Status}' "${build_deps_package}" 2>/dev/null | grep -qx installed; then
            echo "Removing stale generated package: ${build_deps_package}"
            sudo apt-get remove -y "${build_deps_package}"
        fi

        # Simulate the install first; refuse to proceed if APT would downgrade anything.
        sim_out="$(sudo "${apt_tool[@]}" -s install "${deb_pkg}" || true)"
        if echo "${sim_out}" | grep -Eqi '(^|\n)The following packages will be DOWNGRADED:|(^|\n)Downgraded:|DOWNGRADED'; then
            echo "ERROR: Refusing to install build-dependencies because APT plans to downgrade packages." >&2
            echo "---- APT simulation output (downgrade-related lines) ----" >&2
            echo "${sim_out}" | grep -Ei 'DOWNGRADED|Downgrad' >&2 || true
            echo "--------------------------------------------------------" >&2
            exit 1
        fi

        # Proceed with the real install.
        sudo "${apt_tool[@]}" install -y "${deb_pkg}"
    )
}

# 1. Setup absolute paths
ROOT_DIR="$(pwd)"
OUTPUT_DIR="$ROOT_DIR/deb"
SOURCE_DIR="$ROOT_DIR/source"

# 2. Clean previous output folder
if [ -d "$OUTPUT_DIR" ]; then
    echo "Removing existing deb/ folder..."
    rm -rf "$OUTPUT_DIR"
fi
mkdir -p "$OUTPUT_DIR"

# 3. Prepare source repository
if [[ -t 0 ]]; then
    read -r -p "Run 'git submodule update --init'? [Y/n] " _ans
    if [[ "${_ans:-}" =~ ^[Nn]([Oo])?$ ]]; then
        echo "Skipping: git submodule update --init"
    else
        git submodule update --init
    fi
else
    # Non-interactive mode: keep existing behavior
    git submodule update --init
fi
cd "$SOURCE_DIR"

# Remove debian folder if it already exists to avoid copy conflicts
if [ -d "debian" ]; then
    echo "Cleaning existing debian/ folder in source..."
    rm -rf debian
fi

git reset --hard HEAD
git clean -fd

# 4. Copy fresh debian configuration
cp -R ../debian ./

# 5. Install build dependencies
if [[ -t 0 ]]; then
    read -r -p "Install build dependencies (refuse downgrades)? [Y/n] " _ans
    if [[ "${_ans:-}" =~ ^[Nn]([Oo])?$ ]]; then
        echo "Skipping: build-dependency installation"
    else
        install_build_deps_no_downgrades "${PWD}/debian/control"
    fi
else
    # Non-interactive mode: keep existing behavior
    install_build_deps_no_downgrades "${PWD}/debian/control"
fi

# 6. Build the package (outputs to parent directory)
preflight_check_gstreamer_versions "${PWD}/debian/control" "${PWD}/debian/changelog"
debuild -b -uc -us

# 7. Move artifacts to the output directory
# Using a glob that matches common Debian build outputs
mv ../*.deb ../*.changes ../*.buildinfo ../*.ddeb ../*.build "$OUTPUT_DIR/" 2>/dev/null || true
# Allow _apt to traverse into the home directory (execute-only, not read) and read the debs.
chmod o+x "${HOME}" 2>/dev/null || true
chmod a+r "${OUTPUT_DIR}"/*.deb 2>/dev/null || true

# 8. Success Cleanup
echo "Build successful. Cleaning up source directory..."
git reset --hard HEAD
git clean -fd
# Also remove the copied debian folder specifically
rm -rf debian

echo "--------------------------------------------------"
echo "Success! Files are located in: $OUTPUT_DIR"
