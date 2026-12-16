import os
import tempfile
import unittest

import desktop_sweep


def write_entry(directory, name, exec_line):
    path = os.path.join(directory, name)
    with open(path, "w") as handle:
        handle.write(f"[Desktop Entry]\nType=Application\nName=x\nExec={exec_line}\n")
    return path


class DesktopSweepTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.mkdtemp()

    def test_existing_binary_is_kept(self):
        path = write_entry(self.directory, "a.desktop", "/bin/sh -c true")
        self.assertFalse(desktop_sweep.entry_is_lost(path))

    def test_missing_binary_is_lost(self):
        path = write_entry(self.directory, "a.desktop", "/nonexistent/app %u")
        self.assertTrue(desktop_sweep.entry_is_lost(path))

    def test_env_prefix_with_unset_options_is_skipped(self):
        path = write_entry(self.directory, "a.desktop", "env -u A -u B X=1 /bin/sh %u")
        self.assertFalse(desktop_sweep.entry_is_lost(path))

    def test_missing_interpreter_script_is_lost(self):
        path = write_entry(self.directory, "a.desktop", "python3 /nonexistent/app.py")
        self.assertTrue(desktop_sweep.entry_is_lost(path))

    def test_bare_command_in_user_bin_is_kept_under_minimal_path(self):
        home_bin = os.path.expanduser("~/.local/bin")
        name = next(n for n in os.listdir(home_bin) if os.access(os.path.join(home_bin, n), os.X_OK))
        original = os.environ["PATH"]
        os.environ["PATH"] = "/usr/local/bin:/usr/bin"
        try:
            path = write_entry(self.directory, "a.desktop", name)
            self.assertFalse(desktop_sweep.entry_is_lost(path))
        finally:
            os.environ["PATH"] = original

    def test_path_on_unmounted_drive_is_kept(self):
        self.assertTrue(desktop_sweep.on_unmounted_drive("/mnt/definitely-not-mounted/app"))
        path = write_entry(self.directory, "a.desktop", "/mnt/definitely-not-mounted/app")
        self.assertFalse(desktop_sweep.entry_is_lost(path))

    def test_broken_symlink_is_lost(self):
        link = os.path.join(self.directory, "l.desktop")
        os.symlink("/nonexistent/target.desktop", link)
        self.assertTrue(desktop_sweep.entry_is_lost(link))

    def test_dry_run_removes_nothing(self):
        path = write_entry(self.directory, "a.desktop", "/nonexistent/app")
        desktop_sweep.sweep([self.directory], dry_run=True, report=lambda text: None)
        self.assertTrue(os.path.exists(path))

    def test_sweep_removes_only_lost_entries(self):
        lost = write_entry(self.directory, "lost.desktop", "/nonexistent/app")
        kept = write_entry(self.directory, "kept.desktop", "/bin/sh")
        desktop_sweep.sweep([self.directory], dry_run=False, report=lambda text: None)
        self.assertFalse(os.path.exists(lost))
        self.assertTrue(os.path.exists(kept))


if __name__ == "__main__":
    unittest.main()
