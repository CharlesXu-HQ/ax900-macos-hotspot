import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch


class HotspotTests(unittest.TestCase):
    def setUp(self):
        path = Path(__file__).with_name("hotspot.py")
        self.assertTrue(path.exists(), "One-click controller is not implemented")
        spec = importlib.util.spec_from_file_location("hotspot", path)
        self.h = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(self.h)

    def test_vm_identity_requires_our_binary_name_and_disk(self):
        command = (f"{self.h.QEMU} -name ax900-local-link -drive "
                   f"if=virtio,format=qcow2,file={self.h.STATE / 'disk.qcow2'}")
        self.assertTrue(self.h.owned_vm_command(command))
        self.assertFalse(self.h.owned_vm_command(command.replace("ax900-local-link", "other")))
        self.assertFalse(self.h.owned_vm_command(command.replace("disk.qcow2", "other.qcow2")))
        self.assertFalse(self.h.owned_vm_command("/usr/bin/echo " + command))

    def test_connection_info_reads_local_credentials_not_source_constants(self):
        with tempfile.TemporaryDirectory() as directory:
            state = Path(directory)
            (state / "hostapd.conf").write_text(
                "ssid=Example-Hotspot\nwpa_passphrase=example-only-123%\n")
            with patch.object(self.h, "STATE", state):
                info = self.h.connection_info()
            self.assertIn("Example-Hotspot", info)
            self.assertIn("example-only-123%", info)
            self.assertIn("192.168.77.1:8080", info)

    def test_only_exact_installer_device_and_whole_disks_are_selected(self):
        tree = [
            {"idVendor": 0x1234, "idProduct": 0x5723,
             "IORegistryEntryChildren": [{"BSD Name": "disk1"}]},
            {"idVendor": 0xA69C, "idProduct": 0x5723,
             "IORegistryEntryChildren": [{"BSD Name": "disk23",
                 "IORegistryEntryChildren": [{"BSD Name": "disk23s1"}]}]},
            {"idVendor": 0x368B, "idProduct": 0x8D85},
        ]
        self.assertEqual(self.h.installer_disks(tree), ["disk23"])

    def test_stopping_twice_never_sends_shutdown_to_an_unknown_process(self):
        with patch.object(self.h, "vm_pid", return_value=None), \
             patch.object(self.h, "remove_proof") as remove, \
             patch.object(self.h, "ssh") as ssh:
            self.h.stop()
            self.h.stop()
            self.assertEqual(remove.call_count, 2)
            ssh.assert_not_called()

    def test_repeated_start_does_not_launch_or_restart_services(self):
        with patch.object(self.h, "vm_pid", return_value=42), \
             patch.object(self.h, "ensure_proof"), \
             patch.object(self.h, "healthy", return_value=True), \
             patch.object(self.h, "ssh") as ssh, \
             patch.object(self.h.subprocess, "Popen") as launch:
            self.h.start()
            ssh.assert_not_called()
            launch.assert_not_called()

    def test_foreign_launchd_job_is_not_removed(self):
        foreign = subprocess.CompletedProcess([], 0, "ProgramArguments = /unrelated/server", "")
        with patch.object(self.h, "run", return_value=foreign) as run:
            with self.assertRaises(RuntimeError):
                self.h.remove_proof()
            self.assertEqual(run.call_count, 1)

    def test_failed_new_boot_is_cleaned_up_but_existing_vm_is_preserved(self):
        for existing in (None, 42):
            with self.subTest(existing=existing), \
                 patch.object(self.h, "vm_pid", return_value=existing), \
                 patch.object(self.h, "ensure_proof"), \
                 patch.object(self.h, "healthy", return_value=False), \
                 patch.object(self.h, "launch_vm"), \
                 patch.object(self.h, "wait_for_ssh", side_effect=RuntimeError("boot failed")), \
                 patch.object(self.h, "stop") as stop:
                with self.assertRaisesRegex(RuntimeError, "boot failed"):
                    self.h.start()
                self.assertEqual(stop.call_count, 1 if existing is None else 0)


if __name__ == "__main__":
    unittest.main()
