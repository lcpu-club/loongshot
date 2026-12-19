#!/usr/bin/env python3

import os
import re
import requests
from collections import defaultdict
import tarfile
import tempfile
import json
import sys

mirror_loong64 = "https://loongarchlinux.lcpu.dev/loongarch/archlinux/"
config_file = os.path.join(os.path.expanduser('~'), '.dbconfig.json')
try:
    with open(config_file, 'r') as f:
        config = json.load(f)
        mirror_loong64 = config['mirrors']['loong64']
except Exception as e:
    print(f"Config error: {e}", file=sys.stderr)

def extract_tar_gz(tar_gz_path, extract_path):
    with tarfile.open(tar_gz_path, "r:gz") as tar:
        tar.extractall(path=extract_path, filter='data')

def download_file(source, dest):
    headers = {"User-Agent": "Mozilla/5.0", }
    repo_path = os.path.dirname(dest)
    if not os.path.exists(repo_path):
        os.makedirs(repo_path)
    try:
        # Download the file and save it to dest_path
        response = requests.get(source, headers=headers)
        response.raise_for_status()
        with open(dest, 'wb') as out_file:
            out_file.write(response.content)
    except Exception as e:
        print(f"Error downloading file: {e}")

def extract_lib_name_and_version(lib_line):
    """Extract library name and version from the given line."""
    match = re.match(r'^(.*/)?(lib[a-zA-Z0-9_-]+)\.so((\.[A-Za-z0-9_]+)+)$', lib_line)
    if match:
        lib_name = match.group(2)  # Capture full library name with version
        version = match.group(3)  # Capture version segments
        return lib_name, version
    return None, None

def scan_directory_for_libs(dir_path, filename):
    """Scan the given directory for 'links' files and extract libraries and their versions."""
    lib_versions = defaultdict(lambda: defaultdict(set))

    for entry in os.listdir(dir_path):
        entry_path = os.path.join(dir_path, entry)
        if os.path.isdir(entry_path):
            links_file_path = os.path.join(entry_path, filename)
            if os.path.isfile(links_file_path):
                try:
                    with open(links_file_path, 'r') as f:
                        for line in f:
                            lib_name, version = extract_lib_name_and_version(line.strip())
                            if lib_name and version:  # Ignore non library lines
                                lib_versions[lib_name][entry].add(version)
                except Exception as e:
                    print(f"Error reading {links_file_path}: {e}")
    return lib_versions

def find_orphan_libs(links, files):
    white_list = {'libc', 'libdeepin_pw_check', 'libetebase'}
    for lib_name, pkg_name in links.items():
        if lib_name in white_list:
            continue
        for pkg, version in pkg_name.items():
            allversion = set().union(*files[lib_name].values())
            missing = version - allversion
            for ver in missing:
                print(f"{pkg} links to orphan {lib_name}.so{ver}")

def main():
    temp_dir = tempfile.TemporaryDirectory()
    links_dir = os.path.join(temp_dir.name, 'links')
    os.makedirs(links_dir)
    files_dir = os.path.join(temp_dir.name, 'files')
    os.makedirs(files_dir)
    download_file(f"{mirror_loong64}core/os/loong64/core.files.tar.gz",
                  f"{temp_dir.name}/core.files.tar.gz")
    print("core.files.tar.gz has downloaded.")
    extract_tar_gz(f"{temp_dir.name}/core.files.tar.gz", files_dir)
    download_file(f"{mirror_loong64}extra/os/loong64/extra.files.tar.gz",
                  f"{temp_dir.name}/extra.files.tar.gz")
    print("extra.files.tar.gz has downloaded.")
    extract_tar_gz(f"{temp_dir.name}/extra.files.tar.gz", files_dir)

    download_file(f"{mirror_loong64}core/os/loong64/core.links.tar.gz",
                  f"{temp_dir.name}/core.links.tar.gz")
    print("core.links.tar.gz has downloaded.")
    extract_tar_gz(f"{temp_dir.name}/core.links.tar.gz", links_dir)

    download_file(f"{mirror_loong64}extra/os/loong64/extra.links.tar.gz",
                  f"{temp_dir.name}/extra.links.tar.gz")
    print("extra.links.tar.gz has downloaded.")
    extract_tar_gz(f"{temp_dir.name}/extra.links.tar.gz", links_dir)

    links_libs = scan_directory_for_libs(links_dir, 'links')
    files_libs = scan_directory_for_libs(files_dir, 'files')
    pkgs = find_orphan_libs(links_libs, files_libs)

if __name__ == "__main__":
    main()
