"""Probe system AC-4 and optionally the current Rust JNI library via adb.

No app install, queue changes, permissions, focus requests or audible recording
playback. Native AudioTrack checks write silence. Evidence stays in a temp dir.
"""
import argparse
import hashlib
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEVICE = "/data/local/tmp/baka-ac4-check"
SAMPLES = ("dolby", "dolbyajoc448", "dolbyajoc1500")


def run(*args):
    return subprocess.run([str(a) for a in args], check=True)


def dex(sdk, output, source):
    classes = output / source.stem
    classes.mkdir()
    android = sdk / "platforms/android-37.0/android.jar"
    run("javac", "--release", "17", "-cp", android, "-d", classes, source)
    jar = output / (source.stem + ".jar")
    run(sdk / "build-tools/36.1.0/d8.bat", "--lib", android, "--min-api", "29",
        "--output", jar, *classes.rglob("*.class"))
    return jar


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk", type=Path, required=True)
    parser.add_argument("--samples", type=Path, required=True)
    parser.add_argument("--library", type=Path)
    args = parser.parse_args()
    output = Path(tempfile.mkdtemp(prefix="baka-ac4-device-"))
    sources = [ROOT / "android/app/src/androidTest/java/com/ryanheise/just_audio/BakaAc4SystemProbe.java"]
    if args.library:
        if not args.library.is_file():
            parser.error("--library must be the built arm64 libbaka_ffi.so")
        sources.append(ROOT / "tools/ac4-device-probe/com/ryanheise/just_audio/BakaAc4Decoder.java")
    jars = [dex(args.sdk, output, source) for source in sources]
    manifest = {"samples": {}, "librarySha256": None}
    run("adb", "shell", "mkdir", "-p", DEVICE)
    uploaded = []
    try:
        for name in SAMPLES:
            path = args.samples / (name + ".mp4")
            manifest["samples"][name] = hashlib.sha256(path.read_bytes()).hexdigest()
            target = DEVICE + "/" + path.name
            run("adb", "push", path, target)
            uploaded.append(target)
        if args.library:
            target = DEVICE + "/libbaka_ffi.so"
            run("adb", "push", args.library, target)
            uploaded.append(target)
            manifest["librarySha256"] = hashlib.sha256(args.library.read_bytes()).hexdigest()
        for index, jar in enumerate(jars):
            target = DEVICE + "/" + jar.name
            run("adb", "push", jar, target)
            uploaded.append(target)
            command = ["adb", "shell", "CLASSPATH=" + target, "app_process", "/system/bin",
                       "com.ryanheise.just_audio." + sources[index].stem]
            if index:
                command.append(DEVICE + "/libbaka_ffi.so")
            command.extend(DEVICE + "/" + name + ".mp4" for name in SAMPLES)
            result = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=45)
            (output / (jar.stem + ".stdout.txt")).write_text(result.stdout, encoding="utf-8")
            (output / (jar.stem + ".stderr.txt")).write_text(result.stderr, encoding="utf-8")
            print(result.stdout, flush=True)
            if result.returncode:
                raise RuntimeError(f"Device probe exited {result.returncode}; see {output}")
            if index:
                rows = [json.loads(line.removeprefix("AC4_NATIVE "))
                        for line in result.stdout.splitlines() if line.startswith("AC4_NATIVE ")]
                if len(rows) != len(SAMPLES) or any("error" in row for row in rows):
                    raise RuntimeError(f"Native PCM probe failed; see {output}")
    finally:
        (output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
        if uploaded:
            run("adb", "shell", "rm", "-f", *uploaded)
        print(f"Evidence: {output}", flush=True)


if __name__ == "__main__":
    main()
