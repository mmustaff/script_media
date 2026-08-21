#!/bin/bash
set -euo pipefail

DEB_DIR="${1:-$(pwd)}"
SCOPE="${FFMPEG_SCOPE:-runtime}"
FORCE_REINSTALL="${FORCE_REINSTALL:-0}"

if [[ -n "${FFMPEG_FLAVOR:-}" ]]; then
    FLAVOR="${FFMPEG_FLAVOR}"
elif dpkg-query -W -f='${db:Status-Status}' 'libavcodec-extra*' 2>/dev/null | grep -qx installed; then
    FLAVOR="extra"
else
    FLAVOR="standard"
fi

case "$FLAVOR" in
    extra|standard)
        ;;
    *)
        echo "Usage: FFMPEG_FLAVOR=extra|standard FFMPEG_SCOPE=runtime|all $0 [deb-directory]" >&2
        exit 2
        ;;
esac

case "$SCOPE" in
    runtime|all)
        ;;
    *)
        echo "Usage: FFMPEG_FLAVOR=extra|standard FFMPEG_SCOPE=runtime|all $0 [deb-directory]" >&2
        exit 2
        ;;
esac

mapfile -t debs < <(find "$DEB_DIR" -maxdepth 1 -type f -name '*.deb' -print | sort)
if ((${#debs[@]} == 0)); then
    echo "No .deb files found in $DEB_DIR" >&2
    exit 1
fi

selected=()
for deb in "${debs[@]}"; do
    package="$(dpkg-deb -f "$deb" Package)"
    case "$package" in
        libavcodec-extra[0-9]*|libavfilter-extra[0-9]*|libavformat-extra[0-9]*|libavcodec-extra|libavfilter-extra|libavformat-extra)
            [[ "$FLAVOR" == extra ]] && selected+=("$deb")
            ;;
        libavcodec[0-9]*|libavfilter[0-9]*|libavformat[0-9]*)
            [[ "$FLAVOR" == standard ]] && selected+=("$deb")
            ;;
        ffmpeg-build-deps)
            ;;
        *)
            selected+=("$deb")
            ;;
    esac
done

if [[ "$SCOPE" == runtime ]]; then
    runtime=()
    for deb in "${selected[@]}"; do
        package="$(dpkg-deb -f "$deb" Package)"
        case "$package" in
            ffmpeg|ffplay|libavcodec[0-9]*|libavcodec-extra[0-9]*|libavdevice[0-9]*|libavfilter[0-9]*|libavfilter-extra[0-9]*|libavformat[0-9]*|libavformat-extra[0-9]*|libavutil[0-9]*|libswresample[0-9]*|libswscale[0-9]*)
                runtime+=("$deb")
                ;;
        esac
    done
    selected=("${runtime[@]}")
fi

echo "FFmpeg flavor: $FLAVOR; scope: $SCOPE"
if ((${#selected[@]} == 0)); then
    echo "No packages matched the selected flavor and scope."
    exit 0
fi

echo "Installing from $DEB_DIR:"
printf '  %s\n' "${selected[@]##*/}"

for deb in "${selected[@]}"; do
    package="$(dpkg-deb -f "$deb" Package)"
    version="$(dpkg-deb -f "$deb" Version)"
    installed_version="$(dpkg-query -W -f='${Version}' "$package" 2>/dev/null || true)"
    if [[ -n "$installed_version" ]] && dpkg --compare-versions "$version" lt "$installed_version"; then
        echo "ERROR: Refusing version downgrade: $package $installed_version -> $version" >&2
        echo "Set ALLOW_VERSION_DOWNGRADE=1 to permit it." >&2
        if [[ "${ALLOW_VERSION_DOWNGRADE:-0}" != 1 ]]; then
            exit 1
        fi
    fi
done

if [[ "${FORCE_REINSTALL:-0}" == 1 ]]; then
    echo "FORCE_REINSTALL=1: reinstalling packages even when the version string matches the installed copy."
fi

install_args=(install -y --allow-downgrades)
if [[ "${FORCE_REINSTALL:-0}" == 1 ]]; then
    install_args+=(--reinstall)
fi

if [[ "${DRY_RUN:-0}" == 1 ]]; then
    sudo apt-get -s "${install_args[@]}" "${selected[@]}"
else
    sudo apt-get "${install_args[@]}" "${selected[@]}"
fi
