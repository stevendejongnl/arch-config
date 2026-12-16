#!/usr/bin/env python3
"""Remove user .desktop entries whose application no longer exists.

Scans ~/.local/share/applications and ~/.config/autostart. System and
flatpak entries are package-managed and are never touched.
Use --dry-run to only report.
"""
import os
import shlex
import shutil
import sys

INTERPRETERS = {"python", "python3", "sh", "bash", "zsh", "node", "perl", "ruby"}
USER_BIN_DIRECTORIES = [".local/bin", "bin", ".cargo/bin", "go/bin", ".npm-global/bin", ".local/share/JetBrains/Toolbox/scripts"]
ENV_OPTIONS_WITH_VALUE = {"-u", "-C", "-S", "--unset", "--chdir", "--split-string"}


def default_directories():
    home = os.path.expanduser("~")
    return [
        os.path.join(home, ".local/share/applications"),
        os.path.join(home, ".config/autostart"),
    ]


def read_desktop_entry(path):
    values = {}
    with open(path, errors="replace") as handle:
        for line in handle:
            line = line.strip()
            if line.startswith("[") and line != "[Desktop Entry]" and values:
                break
            key, separator, value = line.partition("=")
            if separator and key not in values:
                values[key] = value
    return values


def strip_env_prefix(argv):
    if not argv or os.path.basename(argv[0]) != "env":
        return argv
    index = 1
    while index < len(argv):
        token = argv[index]
        if token in ENV_OPTIONS_WITH_VALUE:
            index += 2
        elif token.startswith("-") or "=" in token:
            index += 1
        else:
            break
    return argv[index:]


def split_command(exec_line):
    try:
        argv = shlex.split(exec_line)
    except ValueError:
        argv = exec_line.split()
    return strip_env_prefix(argv)


def user_search_path():
    home = os.path.expanduser("~")
    extra = [f"{home}/{name}" for name in USER_BIN_DIRECTORIES]
    return os.pathsep.join(extra + [os.environ.get("PATH", "")])


def mount_root(path):
    parts = path.split("/")
    depth = 4 if path.startswith("/run/media/") else 3
    if len(parts) <= depth or path.split("/")[1] not in ("mnt", "media", "run"):
        return None
    if path.startswith("/run/") and not path.startswith("/run/media/"):
        return None
    return "/".join(parts[:depth])


def on_unmounted_drive(path):
    root = mount_root(path)
    return root is not None and not os.path.ismount(root)


def command_exists(command):
    command = os.path.expanduser(command)
    if os.path.isabs(command):
        return os.access(command, os.X_OK) or on_unmounted_drive(command)
    return shutil.which(command, path=user_search_path()) is not None


def first_path_argument(arguments):
    for argument in arguments:
        if argument == "-c":
            return None
        if argument.startswith(("/", "~")):
            return argument
    return None


def script_target_exists(argv):
    if os.path.basename(argv[0]) not in INTERPRETERS:
        return True
    target = first_path_argument(argv[1:])
    if target is None:
        return True
    target = os.path.expanduser(target)
    return os.path.exists(target) or on_unmounted_drive(target)


def entry_is_lost(path):
    if os.path.islink(path) and not os.path.exists(path):
        return True
    entry = read_desktop_entry(path)
    if entry.get("Type", "Application") != "Application":
        return False
    try_exec = entry.get("TryExec")
    if try_exec:
        return not command_exists(try_exec)
    argv = split_command(entry.get("Exec", ""))
    if not argv:
        return False
    return not (command_exists(argv[0]) and script_target_exists(argv))


def list_desktop_files(directories):
    for directory in directories:
        if not os.path.isdir(directory):
            continue
        for name in sorted(os.listdir(directory)):
            if name.endswith(".desktop"):
                yield os.path.join(directory, name)


def find_lost_entries(directories):
    return [path for path in list_desktop_files(directories) if entry_is_lost(path)]


def sweep(directories, dry_run, remove=os.remove, report=print):
    lost = find_lost_entries(directories)
    for path in lost:
        report(f"{'would remove' if dry_run else 'removed'}: {path}")
        if not dry_run:
            remove(path)
    report(f"{len(lost)} lost entries")
    return lost


def main(argv):
    sweep(default_directories(), dry_run="--dry-run" in argv)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
