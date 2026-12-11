#!/usr/bin/env bash
set -e

# Configuration
SITE_URL="https://github.io"

# Helper function to format bytes into human-readable sizes (cross-platform: Linux and macOS)
format_bytes() {
    local bytes="$1"
    if command -v numfmt >/dev/null 2>&1; then
        numfmt --to=iec --suffix=B "${bytes}"
    else
        awk -v b="${bytes}" 'BEGIN {
            split("B KB MB GB TB", unit, " ");
            i = 1;
            while (b >= 1024 && i < 5) { b /= 1024; i++ }
            printf (i == 1 ? "%d%s" : "%.1f%s"), b, unit[i]
        }'
    fi
}

generate_html() {
    local target_dir="$1"
    local title="$2"
    local parent_path="$3"
    local file_pattern="$4"

    echo "Generating index for: ${target_dir}"
    mkdir -p "${target_dir}"

    local tmp_list
    tmp_list=$(mktemp)

    # Build find arguments safely from space-separated patterns (*.exe *.msi *.zip)
    local find_args=()
    for pat in $file_pattern; do
        if [[ ${#find_args[@]} -gt 0 ]]; then
            find_args+=("-o")
        fi
        find_args+=("-name" "$pat")
    done

    # Find all matching files recursively
    while IFS= read -r -d '' filepath; do
        filename="${filepath##*/}"

        if [[ "${filename}" == "index.html" || "${filename}" == "CONTENT.md" ]]; then
            continue
        fi

        # Relative path from target_dir so links work if files are in subfolders
        rel_path="${filepath#"${target_dir}"/}"

        local pkg_name=""
        local pkg_ver=""

        if [[ "${filename}" =~ ^([^_]+)_([^_]+)_.*\.(deb|rpm)$ ]]; then
            # Matches name_version_arch.deb and name_version_arch.rpm
            pkg_name="${BASH_REMATCH[1]}"
            pkg_ver="${BASH_REMATCH[2]}"
        elif [[ "${filename}" =~ ^(.+)-([0-9][^-]*)(-[^-]+)?\.[^.]+\.rpm$ ]]; then
            # Fallback for standard hyphenated RPMs: name-version-release.arch.rpm
            pkg_name="${BASH_REMATCH[1]}"
            pkg_ver="${BASH_REMATCH[2]}"
        elif [[ "${filename}" =~ ^(.+)[-_][vV]?([0-9]+\.[0-9]+(\.[0-9]+)*)([-_].*)?\.(exe|msi|zip)$ ]]; then
            # Windows installers and archives: .exe, .msi, .zip
            pkg_name="${BASH_REMATCH[1]}"
            pkg_ver="${BASH_REMATCH[2]}"
        else
            pkg_name="${filename%%[-_]*}"
            pkg_ver="Other"
        fi

        # Normalize package name so Setup/Installer variants group together
        pkg_name="${pkg_name%-Setup}"
        pkg_name="${pkg_name%-Installer}"

        # Get exact file size in bytes (cross-platform: Linux and macOS)
        local file_bytes
        if stat --version >/dev/null 2>&1; then
            file_bytes=$(stat -c%s "${filepath}")
        else
            file_bytes=$(stat -f%z "${filepath}")
        fi

        printf "%s\t%s\t%s\t%s\t%s\n" "${pkg_name}" "${pkg_ver}" "${filepath}" "${rel_path}" "${file_bytes}" >> "${tmp_list}"
    done < <(find "${target_dir}" -type f \( "${find_args[@]}" \) -print0)

    # Write table header
    cat << 'EOF' > "${target_dir}/CONTENT.md"

| File | Size | SHA-256 |
| :--- | ---: | :--- |
EOF
    echo "|&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;|&emsp;&emsp;&emsp;&emsp;&emsp;&emsp;" >> "${target_dir}/CONTENT.md"

    local current_group=""

    if [[ -s "${tmp_list}" ]]; then
        # Pre-calculate total bytes per (pkg_name + pkg_ver) group and attach it as column 6
        local tmp_sorted
        tmp_sorted=$(mktemp)

        sort -t$'\t' -k1,1 -k2,2r "${tmp_list}" > "${tmp_sorted}"

        awk -F'\t' '
            {
                key = $1 "\t" $2
                sum[key] += $5
                lines[NR] = $0
                keys[NR] = key
            }
            END {
                for (i = 1; i <= NR; i++) {
                    print lines[i] "\t" sum[keys[i]]
                }
            }
        ' "${tmp_sorted}" | while IFS=$'\t' read -r pkg_name pkg_ver filepath rel_path file_bytes group_bytes; do
            filename="${filepath##*/}"
            echo "  Found: $rel_path"

            local group_header="${pkg_name} — v${pkg_ver}"
            if [[ "${pkg_ver}" == "Other" ]]; then
                group_header="${pkg_name}"
            fi

            if [[ "${group_header}" != "${current_group}" ]]; then
                local total_size
                total_size=$(format_bytes "${group_bytes}")
                echo "| **${group_header}** | **${total_size}** | |" >> "${target_dir}/CONTENT.md"
                current_group="${group_header}"
            fi

            local filesize
            filesize=$(format_bytes "${file_bytes}")

            if command -v sha256sum >/dev/null 2>&1; then
                filesha=$(sha256sum "${filepath}" | cut -d' ' -f1)
            else
                filesha=$(shasum -a 256 "${filepath}" | cut -d' ' -f1)
            fi

            safe_filename="${filename//|/\\|}"
            echo "| &nbsp;&nbsp;[${safe_filename}](${rel_path}) | ${filesize} | \`${filesha}\` |" >> "${target_dir}/CONTENT.md"
        done

        rm -f "${tmp_sorted}"
    else
        echo "  [Warning] No matching files found in ${target_dir} for pattern: ${file_pattern}"
    fi

    rm -f "${tmp_list}"
}

# Execute page configurations
generate_html "apt/pool/main" "DEB Package Pool" "${SITE_URL}/" "*.deb"
generate_html "rpm" "RPM Package Pool" "${SITE_URL}/" "*.rpm"
generate_html "msi" "Windows Package Pool" "${SITE_URL}/" "*.exe *.msi *.zip"

echo "Directory browser pages created successfully!"
