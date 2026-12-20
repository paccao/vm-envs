#!/usr/bin/env python3

from __future__ import annotations

import argparse
import json
import os
import platform
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import tomllib
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
MODULES_DIR = ROOT / "modules"
STATE_DIR = ROOT / ".state"
QEMU = "qemu-system-x86_64"
GUEST_USER = "dev"


class VmError(RuntimeError):
    pass


def run_command(
    args: list[str],
    *,
    cwd: Path | None = None,
    env: dict[str, str] | None = None,
    check: bool = True,
    quiet: bool = False,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        args,
        cwd=cwd,
        env=env,
        text=True,
        check=check,
        stdout=subprocess.DEVNULL if quiet else None,
        stderr=subprocess.DEVNULL if quiet else None,
    )


def module_configs() -> dict[str, dict[str, Any]]:
    modules: dict[str, dict[str, Any]] = {}

    for config_path in sorted(MODULES_DIR.glob("*/module.toml")):
        name = config_path.parent.name

        if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]*", name):
            raise VmError(f"Invalid module directory name: {name}")

        config = tomllib.loads(config_path.read_text())
        if config.get("name") != name:
            raise VmError(f"{config_path} must set name = {name!r}")

        port = int(config["ssh_port"])
        if not 1024 < port < 65536:
            raise VmError(f"{name}: ssh_port must be between 1025 and 65535")

        modules[name] = config

    ports: dict[int, str] = {}
    for name, config in modules.items():
        port = int(config["ssh_port"])
        if port in ports:
            raise VmError(f"Modules {ports[port]!r} and {name!r} share SSH port {port}")
        ports[port] = name

    return modules


def module_dir(name: str) -> Path:
    modules = module_configs()
    if name not in modules:
        available = ", ".join(sorted(modules)) or "(none)"
        raise VmError(f"Unknown module {name!r}. Available modules: {available}")
    return MODULES_DIR / name


def state_dir(name: str) -> Path:
    return STATE_DIR / name


def paths_for(name: str) -> dict[str, Path]:
    directory = state_dir(name)
    return {
        "directory": directory,
        "disk": directory / "disk.qcow2",
        "pid": directory / "qemu.pid",
        "qmp": directory / "qmp.sock",
        "serial": directory / "serial.log",
        "qemu_log": directory / "qemu.log",
        "ssh_key": directory / "ssh_ed25519",
        "known_hosts": directory / "known_hosts",
    }


def ensure_ssh_key(name: str, disk_exists: bool) -> Path:
    paths = paths_for(name)
    private_key = paths["ssh_key"]

    if private_key.exists():
        return private_key

    if disk_exists:
        raise VmError(
            f"{name}: VM disk exists, but its original SSH key is missing. "
            "Do not silently generate a replacement; restore the key or "
            "destroy and recreate the VM."
        )

    paths["directory"].mkdir(parents=True, exist_ok=True)
    run_command(
        [
            "ssh-keygen",
            "-q",
            "-t",
            "ed25519",
            "-N",
            "",
            "-C",
            f"vm-project:{name}",
            "-f",
            str(private_key),
        ]
    )
    private_key.chmod(0o600)
    return private_key


def build_guest_image(name: str, public_key: str, output_dir: Path) -> Path:
    env = os.environ.copy()
    env["VM_AUTHORIZED_KEY"] = public_key
    env["NIX_CONFIG"] = "\n".join(
        value
        for value in (
            env.get("NIX_CONFIG", "").strip(),
            "experimental-features = nix-command flakes",
        )
        if value
    )

    command = [
        "nix",
        "run",
        f"{ROOT}#nixos-rebuild",
        "--",
        "build-image",
        "--image-variant",
        "qcow",
        "--flake",
        f"{ROOT}#{name}",
        "--impure",
    ]

    with tempfile.TemporaryDirectory(prefix=f"{name}-image-") as temp:
        build_dir = Path(temp)
        run_command(command, cwd=build_dir, env=env)

        result = build_dir / "result"
        if not result.exists():
            raise VmError("NixOS image build finished without creating result")

        if result.is_file() and result.suffix == ".qcow2":
            image = result
        else:
            images = sorted(result.resolve().rglob("*.qcow2"))
            if not images:
                raise VmError(f"No qcow2 image found beneath {result}")
            image = images[0]

        output_dir.mkdir(parents=True, exist_ok=True)
        destination = output_dir / "disk.qcow2"
        shutil.copyfile(image, destination)
        destination.chmod(0o600)
        return destination


def process_is_our_qemu(pid: int, disk: Path) -> bool:
    proc_cmdline = Path(f"/proc/{pid}/cmdline")
    try:
        command_line = proc_cmdline.read_bytes().decode(errors="replace")
    except OSError:
        return False

    return QEMU in command_line and str(disk) in command_line


def qemu_pid(name: str) -> int | None:
    paths = paths_for(name)
    pid_file = paths["pid"]

    try:
        pid = int(pid_file.read_text().strip())
    except (OSError, ValueError):
        return None

    try:
        os.kill(pid, 0)
    except OSError:
        return None

    if not process_is_our_qemu(pid, paths["disk"]):
        return None

    return pid


def qmp_command(socket_path: Path, command: str) -> dict[str, Any]:
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
        connection.settimeout(3)
        connection.connect(str(socket_path))
        stream = connection.makefile("rwb")

        greeting = stream.readline()
        if not greeting:
            raise VmError("QEMU closed its QMP connection")

        def request(command_name: str, request_id: int) -> dict[str, Any]:
            payload = (
                json.dumps({"execute": command_name, "id": request_id}).encode()
                + b"\r\n"
            )
            stream.write(payload)
            stream.flush()

            while True:
                line = stream.readline()
                if not line:
                    raise VmError("QEMU closed its QMP connection")
                response = json.loads(line)
                if response.get("id") != request_id:
                    continue
                if "error" in response:
                    raise VmError(f"QMP {command_name} failed: {response['error']}")
                return response.get("return", {})

        request("qmp_capabilities", 1)
        return request(command, 2)


def is_running(name: str) -> bool:
    pid = qemu_pid(name)
    if pid is None:
        return False

    socket_path = paths_for(name)["qmp"]
    if not socket_path.exists():
        return True

    try:
        qmp_command(socket_path, "query-status")
        return True
    except (OSError, ValueError, VmError):
        # The QEMU process still exists. Report it as running rather than
        # risking a second VM or deleting its disk.
        return True


def wait_for_qmp(name: str, timeout: int = 30) -> None:
    socket_path = paths_for(name)["qmp"]
    deadline = time.monotonic() + timeout

    while time.monotonic() < deadline:
        if qemu_pid(name) is None:
            raise VmError(
                f"{name}: QEMU exited during startup; inspect "
                f"{paths_for(name)['qemu_log']}"
            )

        try:
            qmp_command(socket_path, "query-status")
            return
        except (OSError, ValueError, VmError):
            time.sleep(0.5)

    raise VmError(f"{name}: QEMU did not open its QMP socket")


def qemu_command(name: str, config: dict[str, Any]) -> list[str]:
    paths = paths_for(name)
    memory = int(config.get("memory_mib", 4096))
    cpus = int(config.get("cpus", 2))
    port = int(config["ssh_port"])

    return [
        QEMU,
        "-name",
        name,
        "-machine",
        "q35,accel=kvm:tcg",
        "-cpu",
        "max",
        "-smp",
        str(cpus),
        "-m",
        str(memory),
        "-drive",
        f"file={paths['disk']},if=virtio,format=qcow2",
        "-netdev",
        f"user,id=net0,hostfwd=tcp:127.0.0.1:{port}-:22",
        "-device",
        "virtio-net-pci,netdev=net0",
        "-display",
        "none",
        "-monitor",
        "none",
        "-serial",
        f"file:{paths['serial']}",
        "-qmp",
        f"unix:{paths['qmp']},server=on,wait=off",
        "-pidfile",
        str(paths["pid"]),
        "-D",
        str(paths["qemu_log"]),
        "-daemonize",
    ]


def ssh_options(name: str, config: dict[str, Any], scp: bool = False) -> list[str]:
    paths = paths_for(name)
    port_flag = "-P" if scp else "-p"

    return [
        port_flag,
        str(config["ssh_port"]),
        "-i",
        str(paths["ssh_key"]),
        "-o",
        "BatchMode=yes",
        "-o",
        "IdentitiesOnly=yes",
        "-o",
        "ForwardAgent=no",
        "-o",
        "ClearAllForwardings=yes",
        "-o",
        "StrictHostKeyChecking=accept-new",
        "-o",
        f"UserKnownHostsFile={paths['known_hosts']}",
        "-o",
        "ConnectTimeout=4",
    ]


def sync_guest_mise_config(name: str, config: dict[str, Any]) -> None:
    paths = paths_for(name)
    module_mise = module_dir(name) / "mise.toml"
    if not module_mise.is_file():
        raise VmError(f"Missing module mise config: {module_mise}")

    ssh = ["ssh", *ssh_options(name, config)]
    scp = ["scp", *ssh_options(name, config, scp=True)]
    destination = f"{GUEST_USER}@127.0.0.1"

    deadline = time.monotonic() + 180
    while time.monotonic() < deadline:
        result = run_command(
            [*ssh, destination, "true"],
            check=False,
            quiet=True,
        )
        if result.returncode == 0:
            break
        time.sleep(2)
    else:
        raise VmError(
            f"{name}: guest SSH did not become ready. "
            f"See {paths['serial']} and {paths['qemu_log']}."
        )

    run_command(
        [
            *ssh,
            destination,
            "mkdir -p /home/dev/.config/mise",
        ]
    )
    run_command(
        [
            *scp,
            str(module_mise),
            f"{destination}:/home/dev/.config/mise/config.toml",
        ]
    )
    run_command([*ssh, destination, "mise install"])


def start_vm(name: str) -> None:
    configs = module_configs()
    if name not in configs:
        module_dir(name)

    config = configs[name]
    paths = paths_for(name)
    paths["directory"].mkdir(parents=True, exist_ok=True)

    disk_exists = paths["disk"].exists()
    private_key = ensure_ssh_key(name, disk_exists)
    public_key = Path(f"{private_key}.pub").read_text().strip()

    if not disk_exists:
        print(f"{name}: building a self-contained NixOS qcow2 image")
        build_guest_image(name, public_key, paths["directory"])

    if is_running(name):
        print(f"{name}: already running")
    else:
        # Only remove stale runtime files after checking that the recorded
        # process is not this VM.
        paths["qmp"].unlink(missing_ok=True)
        paths["pid"].unlink(missing_ok=True)

        run_command(qemu_command(name, config))
        wait_for_qmp(name)
        print(f"{name}: QEMU started")

    sync_guest_mise_config(name, config)
    print(f"{name}: mise config synchronized and mise install completed")


def wait_for_shutdown(name: str, timeout: int) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if qemu_pid(name) is None:
            return True
        time.sleep(1)
    return qemu_pid(name) is None


def stop_vm(name: str, *, force_after_timeout: bool = False) -> None:
    paths = paths_for(name)

    if not is_running(name):
        print(f"{name}: already stopped")
        paths["pid"].unlink(missing_ok=True)
        paths["qmp"].unlink(missing_ok=True)
        return

    try:
        qmp_command(paths["qmp"], "system_powerdown")
    except (OSError, ValueError, VmError) as error:
        raise VmError(f"{name}: could not request guest shutdown: {error}") from error

    if wait_for_shutdown(name, timeout=90):
        print(f"{name}: stopped; disk data retained")
        return

    if not force_after_timeout:
        raise VmError(
            f"{name}: guest did not shut down within 90 seconds. "
            "The VM is still running and its disk was not changed."
        )

    print(f"{name}: graceful shutdown timed out; requesting QEMU quit")
    qmp_command(paths["qmp"], "quit")
    if not wait_for_shutdown(name, timeout=15):
        raise VmError(f"{name}: QEMU did not exit; VM data was not deleted")


def confirm(expected: str) -> None:
    answer = input(f"Type {expected!r} to continue: ").strip()
    if answer != expected:
        raise VmError("Confirmation did not match; no data was deleted")


def destroy_vm(name: str) -> None:
    paths = paths_for(name)
    if not paths["directory"].exists():
        print(f"{name}: no persisted VM data")
        return

    confirm(f"DELETE {name}")
    stop_vm(name, force_after_timeout=True)
    shutil.rmtree(paths["directory"])
    print(f"{name}: VM data deleted")


def stop_all() -> None:
    failures: list[str] = []

    for name in sorted(module_configs()):
        try:
            stop_vm(name)
        except VmError as error:
            failures.append(str(error))

    if failures:
        raise VmError("\n".join(failures))


def destroy_all() -> None:
    confirm("DELETE ALL")
    failures: list[str] = []

    for name in sorted(module_configs()):
        try:
            stop_vm(name, force_after_timeout=True)
        except VmError as error:
            failures.append(str(error))

    if failures:
        raise VmError(
            "Some VMs could not be stopped; data was retained:\n" + "\n".join(failures)
        )

    for name in sorted(module_configs()):
        paths = paths_for(name)
        if paths["directory"].exists():
            shutil.rmtree(paths["directory"])

    print("All configured VM data deleted")


def self_destruct() -> None:
    confirm("SELF-DESTRUCT")

    # Do not remove disks if a VM could not be stopped.
    failures: list[str] = []
    for name in sorted(module_configs()):
        try:
            stop_vm(name, force_after_timeout=True)
        except VmError as error:
            failures.append(str(error))

    if failures:
        raise VmError(
            "Self-destruct aborted; VM data was retained:\n" + "\n".join(failures)
        )

    if STATE_DIR.exists():
        shutil.rmtree(STATE_DIR)

    venv = ROOT / ".venv"
    if venv.exists():
        shutil.rmtree(venv)

    print("Removed project VM data and .venv")
    print("Shared mise runtimes and host system packages were left installed")


def list_vms() -> None:
    configs = module_configs()
    if not configs:
        print("No VM modules found")
        return

    print(f"{'MODULE':<20} {'STATE':<24} DATA")
    for name in sorted(configs):
        paths = paths_for(name)

        if is_running(name):
            state = "running"
        elif paths["disk"].exists():
            state = "stopped"
        else:
            state = "stopped (not created)"

        data = "present" if paths["disk"].exists() else "-"
        print(f"{name:<20} {state:<24} {data}")


def check_host() -> None:
    if platform.machine() not in {"x86_64", "AMD64"}:
        raise VmError(
            "This initial implementation builds x86_64 guests and requires "
            "an x86_64 Linux host."
        )

    missing = [
        command
        for command in (QEMU, "nix", "ssh", "ssh-keygen", "scp")
        if shutil.which(command) is None
    ]
    if missing:
        raise VmError(
            "Missing host commands: " + ", ".join(missing) + ". Run `mise run setup`."
        )

    if "," in str(STATE_DIR.resolve()):
        raise VmError(
            "QEMU socket/drive arguments do not support commas in this project path."
        )

    if os.access("/dev/kvm", os.R_OK | os.W_OK):
        print("KVM is available; QEMU will prefer hardware acceleration")
    else:
        print(
            "Warning: /dev/kvm is unavailable to this user. QEMU will fall "
            "back to TCG, which is much slower."
        )

    print("Host prerequisites look present")


def main() -> int:
    parser = argparse.ArgumentParser(description="Manage project QEMU VMs")
    subparsers = parser.add_subparsers(dest="command", required=True)

    subparsers.add_parser("check")
    subparsers.add_parser("list")

    for command in ("start", "stop", "destroy"):
        subparser = subparsers.add_parser(command)
        subparser.add_argument("module")

    subparsers.add_parser("stop-all")
    subparsers.add_parser("destroy-all")
    subparsers.add_parser("self-destruct")

    args = parser.parse_args()

    try:
        if args.command == "check":
            check_host()
        elif args.command == "list":
            list_vms()
        elif args.command == "start":
            start_vm(args.module)
        elif args.command == "stop":
            stop_vm(args.module)
        elif args.command == "destroy":
            destroy_vm(args.module)
        elif args.command == "stop-all":
            stop_all()
        elif args.command == "destroy-all":
            destroy_all()
        elif args.command == "self-destruct":
            self_destruct()
        return 0
    except (VmError, subprocess.CalledProcessError, OSError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
