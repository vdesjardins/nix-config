#!/usr/bin/env bash
set -euo pipefail

# Persist amdgpu devcoredump payloads from volatile sysfs before they expire
# or are lost to a subsequent hard hang.

if [ "$#" -lt 1 ]; then
	echo "usage: $0 <devcd-name>" >&2
	exit 2
fi

dev_name="$1"
sysfs_root="${DEVCOREDUMP_SYSFS_ROOT:-/sys/class/devcoredump}"
output_dir="${DEVCOREDUMP_OUTPUT_DIR:-/var/lib/amdgpu-devcoredump}"
keep_count="${DEVCOREDUMP_KEEP_COUNT:-20}"

dev_dir="${sysfs_root}/${dev_name}"
data_file="${dev_dir}/data"
driver_link="${dev_dir}/failing_device/driver"

if [ ! -e "${data_file}" ]; then
	exit 0
fi

if [ ! -L "${driver_link}" ]; then
	exit 0
fi

driver_name="$(basename "$(readlink -f "${driver_link}")")"
if [ "${driver_name}" != "amdgpu" ]; then
	exit 0
fi

mkdir -p "${output_dir}"

timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
tmp_file="$(mktemp "${output_dir}/.${timestamp}-${dev_name}.XXXXXX")"
final_file="${output_dir}/${timestamp}-${dev_name}.bin"

trap 'rm -f "${tmp_file}"' EXIT

if ! cp "${data_file}" "${tmp_file}"; then
	exit 0
fi

if [ ! -s "${tmp_file}" ]; then
	exit 0
fi

chmod 0640 "${tmp_file}"
mv "${tmp_file}" "${final_file}"
trap - EXIT

# Flush the dump before clearing the kernel slot so it survives an imminent hang.
sync "${final_file}" "${output_dir}" || true

# Writing to data releases the kernel devcoredump slot so follow-up timeouts in
# the same burst can also be captured.
if [ -w "${data_file}" ]; then
	printf '1\n' >"${data_file}" || true
fi

if [[ ${keep_count} =~ ^[0-9]+$ ]] && [ "${keep_count}" -gt 0 ]; then
	mapfile -t existing_dumps < <(find "${output_dir}" -maxdepth 1 -type f -name '*.bin' -printf '%f\n' | sort -r)
	if [ "${#existing_dumps[@]}" -gt "${keep_count}" ]; then
		for old_dump in "${existing_dumps[@]:keep_count}"; do
			rm -f "${output_dir}/${old_dump}"
		done
	fi
fi
