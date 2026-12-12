"""Start a private-link Icecast MP3 station and package its RadioExt config."""

import argparse
from contextlib import contextmanager, ExitStack
from http.client import HTTPConnection, HTTPException
from ipaddress import IPv4Address
import json
import os
from pathlib import Path
import secrets
import shutil
import signal
import subprocess
import sys
import time
from xml.etree import ElementTree as XML
from zipfile import ZIP_DEFLATED, ZipFile


ROOT = Path(__file__).resolve().parent
STATION_PATH = "bin/x64/plugins/cyber_engine_tweaks/mods/radioExt/radios/CoopRadio/metadata.json"


def station_config(public_ip, port, mount, data_directory):
    config = json.loads((ROOT / "station.json").read_text(encoding="utf-8"))
    config["streamInfo"]["streamURL"] = f"http://{public_ip}:{port}{mount}"
    destination = data_directory / "VPS-Coop-Radio-station.zip"
    with ZipFile(destination, "w", ZIP_DEFLATED) as archive:
        archive.writestr(STATION_PATH, json.dumps(config, indent=2) + "\n")
        if not IPv4Address(public_ip).is_loopback:
            installer = ROOT / "Install-Coop-Radio.cmd"
            archive.write(installer, installer.name)
    return destination


def icecast_config(port, hostname, mount, directory, source_password, live_password=None):
    root = XML.Element("icecast")
    XML.SubElement(root, "hostname").text = str(hostname)
    XML.SubElement(root, "fileserve").text = "0"
    fallback = mount.replace("/coop-", "/standby-", 1)
    mount_settings = {"mount-name": mount, "hidden": 1, "public": 0, "max-listeners": 4}
    if live_password:
        mount_settings.update({
            "password": live_password,
            "fallback-mount": fallback,
            "fallback-override": 1,
        })
    groups = {
        "limits": {
            "clients": 16, "sources": 2 if live_password else 1, "queue-size": 65536,
            "client-timeout": 30, "header-timeout": 10, "source-timeout": 10,
            "burst-size": 8192,
        },
        "authentication": {
            "source-password": source_password,
            "relay-password": secrets.token_hex(24),
            "admin-user": "admin",
            "admin-password": secrets.token_hex(24),
        },
        "listen-socket": {"port": port, "bind-address": "0.0.0.0"},
        "mount": mount_settings,
        "paths": {"logdir": directory, "webroot": directory, "adminroot": directory},
        "logging": {"accesslog": "access.log", "errorlog": "error.log", "loglevel": 2, "logsize": 1000},
    }
    sections = list(groups.items())
    if live_password:
        sections.append(("mount", {"mount-name": fallback, "hidden": 1, "public": 0, "max-listeners": 4}))
    for name, entries in sections:
        group = XML.SubElement(root, name)
        for key, value in entries.items():
            XML.SubElement(group, key).text = str(value)
    path = directory / "icecast.xml"
    XML.ElementTree(root).write(path, encoding="utf-8", xml_declaration=True)
    return path


def ffmpeg_args(ffmpeg, path, port, mount, password):
    return [
        ffmpeg, "-nostdin", "-hide_banner", "-loglevel", "error",
        "-re", "-stream_loop", "-1", "-i", str(path.resolve()), "-map", "0:a:0",
        "-ar", "44100", "-ac", "2", "-c:a", "libmp3lame", "-b:a", "128k", "-reservoir", "0",
        "-id3v2_version", "0", "-write_xing", "0", "-f", "mp3",
        "-content_type", "audio/mpeg", "-ice_public", "0", "-password", password,
        f"icecast://source@127.0.0.1:{port}{mount}",
    ]


@contextmanager
def process(args):
    with subprocess.Popen(args, stdin=subprocess.DEVNULL) as child:
        try:
            yield child
        finally:
            if child.poll() is None:
                child.terminate()
                try:
                    child.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    child.kill()


def wait_for_http(port, path, expected, children):
    deadline = time.monotonic() + 12
    while time.monotonic() < deadline:
        for name, child in children:
            if child.poll() is not None:
                raise RuntimeError(f"{name} exited with code {child.returncode}")
        connection = HTTPConnection("127.0.0.1", port, timeout=1)
        try:
            connection.request("GET", path)
            with connection.getresponse() as response:
                if expected is None or response.status == expected:
                    return
        except (OSError, HTTPException):
            pass
        finally:
            connection.close()
        time.sleep(0.25)
    status = f" with HTTP {expected}" if expected is not None else ""
    raise RuntimeError(f"Icecast did not respond{status} on port {port}")


def persistent_key(directory, name, size):
    path = directory / name
    if not path.exists():
        path.write_text(secrets.token_hex(size) + "\n", encoding="ascii")
    key = path.read_text(encoding="ascii").strip()
    if len(key) != size * 2 or any(char not in "0123456789abcdef" for char in key):
        raise ValueError(f"Invalid key in {path}")
    return key


def interrupt(signum, frame):
    raise KeyboardInterrupt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("public_ip", type=IPv4Address, help="VPS IPv4 that the players connect to")
    parser.add_argument("track", type=Path, help="MP3 to play on repeat")
    parser.add_argument("--port", type=int, default=8765, help="TCP port, default 8765")
    parser.add_argument("--public-port", type=int, help="Port written to the game config, defaults to --port")
    parser.add_argument("--data-dir", type=Path, default=ROOT, help="Directory for state and station ZIP")
    parser.add_argument("--input-mode", choices=("mp3", "live"), default="mp3",
                        help="Play the file directly or accept a live source with the file as fallback")
    args = parser.parse_args()
    if not 1024 <= args.port <= 65535:
        parser.error("--port must be between 1024 and 65535")
    public_port = args.port if args.public_port is None else args.public_port
    if not 1 <= public_port <= 65535:
        parser.error("--public-port must be between 1 and 65535")
    if args.public_ip.is_unspecified or args.public_ip.is_multicast:
        parser.error("Use a reachable IPv4 address, not a bind or multicast address")
    if not args.track.is_file():
        parser.error(f"Track not found: {args.track}")
    if os.geteuid() == 0:
        parser.error("Run as a regular user; use sudo only to install packages")

    icecast = shutil.which("icecast2")
    ffmpeg = shutil.which("ffmpeg")
    if not icecast or not ffmpeg:
        parser.error("Install icecast2 and ffmpeg on the VPS")

    os.umask(0o077)
    data_directory = args.data_dir.resolve()
    directory = data_directory / ".radio-state"
    signal.signal(signal.SIGTERM, interrupt)
    try:
        directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        listen_key = persistent_key(directory, "listen-key", 16)
        mount = f"/coop-{listen_key}.mp3"
        source_password = secrets.token_hex(24)
        live_password = None
        file_mount = mount
        if args.input_mode == "live":
            live_password = persistent_key(directory, "source-key", 24)
            file_mount = f"/standby-{listen_key}.mp3"
        config = icecast_config(args.port, args.public_ip, mount, directory, source_password, live_password)
        with ExitStack() as children:
            relay = children.enter_context(process([icecast, "-c", str(config)]))
            active = [("Icecast", relay)]
            wait_for_http(args.port, "/", None, active)
            source = children.enter_context(
                process(ffmpeg_args(ffmpeg, args.track, args.port, file_mount, source_password))
            )
            active.append(("FFmpeg", source))
            wait_for_http(args.port, mount, 200, active)
            archive = station_config(args.public_ip, public_port, mount, data_directory)
            if live_password:
                live_config = data_directory / "VPS-Coop-Radio-source.json"
                live_config.write_text(json.dumps({"mount": mount, "password": live_password}) + "\n",
                                       encoding="utf-8")
                print(f"Live source enabled with MP3 fallback. Private sender config: {live_config}", flush=True)
            print(f"Coop Radio is running on TCP {args.port}.", flush=True)
            print(f"Copy this station ZIP to both players: {archive}", flush=True)
            print("Press Ctrl+C to stop the broadcast.", flush=True)
            while all(child.poll() is None for name, child in active):
                time.sleep(0.5)
            ended = next(name for name, child in active if child.poll() is not None)
            raise RuntimeError(f"{ended} stopped")
    except KeyboardInterrupt:
        return 0
    except (OSError, ValueError, RuntimeError) as error:
        print(f"Coop Radio: {error}", file=sys.stderr)
        print(f"Icecast log: {directory / 'error.log'}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
