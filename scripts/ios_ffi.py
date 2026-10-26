#!/usr/bin/env python3
"""Inventory the production C ABI and check Apple link outputs (Python 3.11+)."""

import argparse
from dataclasses import dataclass
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
HEADER = Path("ios/Rust/Headers/baka_ffi.h")
SWIFT_TEST = Path("ios/RunnerTests/RunnerTests.swift")
SYMBOLS_BEGIN = "  // BEGIN GENERATED BAKA FFI SYMBOLS"
SYMBOLS_END = "  // END GENERATED BAKA FFI SYMBOLS"
ARCHIVED_PREFIXES = (
    "baka_lyric_scene_",
    "baka_lyric_viewport_",
    "baka_lyric_document_",
)
RUST_TYPES = {
    "()": "void",
    "bool": "bool",
    "c_char": "char",
    "c_void": "void",
    "f64": "double",
    "i32": "int32_t",
    "i64": "int64_t",
    "u8": "uint8_t",
    "u32": "uint32_t",
    "u64": "uint64_t",
    "usize": "size_t",
    "BakaEngine": "BakaEngine",
}


class IntegrationError(RuntimeError):
    pass


def command_output(args, *, cwd=ROOT, env=None):
    result = subprocess.run(
        [str(arg) for arg in args],
        cwd=cwd,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=False,
    )
    if result.returncode:
        raise IntegrationError(
            f"Command failed ({result.returncode}): {args}\n{result.stdout}"
        )
    return result.stdout


def production_dart_files(root=ROOT):
    """Follow local import/export/part directives, including conditional URIs.

    Archived renderer files are deliberately not roots. If production imports
    them again, their symbols enter the inventory and fail the archive guard.
    """
    lib = (root / "lib").resolve()
    pending, visited = [lib / "main.dart"], set()
    while pending:
        path = pending.pop().resolve()
        if path in visited:
            continue
        if not path.is_relative_to(lib) or not path.is_file():
            raise IntegrationError(f"Invalid local Dart import: {path}")
        visited.add(path)
        source = path.read_text(encoding="utf-8")
        for directive in re.findall(
            r"^\s*(?:import|export|part)\s+['\"][^;]+;", source, re.MULTILINE
        ):
            for uri in re.findall(r"['\"]([^'\"]+)['\"]", directive):
                if uri.startswith("package:baka_music/"):
                    pending.append(lib / uri.removeprefix("package:baka_music/"))
                elif ":" not in uri:
                    pending.append(path.parent / uri)
    return visited


def dart_symbols(root=ROOT):
    symbols = set()
    for path in production_dart_files(root):
        source = path.read_text(encoding="utf-8")
        # The current bridge deliberately uses literal symbol names. Match both
        # lookupFunction<A, B> and lookup<NativeFunction<A>> with nested types.
        for call in re.findall(
            r"\.\s*lookup(?:Function)?\s*<[\s\S]*?>\s*\(\s*([^,\)]+)", source
        ):
            literal = re.fullmatch(r"['\"](baka_[A-Za-z0-9_]+)['\"]\s*", call)
            if literal is None:
                raise IntegrationError(
                    f"Expected a literal Baka FFI symbol in {path}: {call}"
                )
            symbols.add(literal[1])
    if not symbols:
        raise IntegrationError("Production Dart ABI inventory is empty")
    reject_archived(symbols)
    return sorted(symbols)


def production_symbols(root=ROOT):
    # Swift directly hands retained native NSURL capabilities to Rust. Include
    # these native-only calls in header/link/export audits as well as Dart roots.
    native = set()
    for path in (root / "ios/Runner").rglob("*.swift"):
        native.update(
            re.findall(r"\b(baka_[A-Za-z0-9_]+)\s*\(", path.read_text(encoding="utf-8"))
        )
    symbols = sorted(set(dart_symbols(root)) | native)
    reject_archived(symbols)
    return symbols


def c_type(rust_type):
    rust_type = rust_type.strip()
    for prefix, qualifier in (("*const ", "const "), ("*mut ", "")):
        if rust_type.startswith(prefix):
            return qualifier + c_type(rust_type.removeprefix(prefix)) + " *"
    try:
        return RUST_TYPES[rust_type]
    except KeyError as error:
        raise IntegrationError(f"Review new Rust ABI type: {rust_type}") from error


@dataclass(frozen=True)
class Function:
    name: str
    arguments: tuple
    result: str

    def declaration(self):
        arguments = ", ".join(f"{kind} {name}" for name, kind in self.arguments)
        return f"{self.result} {self.name}({arguments or 'void'});"


def rust_functions(root=ROOT):
    functions = {}
    pattern = re.compile(
        r'#\[unsafe\(no_mangle\)\]\s*pub (?:unsafe )?extern "C" fn '
        r"(baka_\w+)\s*\((.*?)\)\s*(?:->\s*([^\{]+))?\s*\{",
        re.DOTALL,
    )
    for path in (root / "rust/crates/baka-ffi/src").rglob("*.rs"):
        for match in pattern.finditer(path.read_text(encoding="utf-8")):
            name, args, result = match.groups()
            if name in functions:
                raise IntegrationError(f"Duplicate Rust ABI definition: {name}")
            arguments = []
            for argument in args.split(","):
                if argument.strip():
                    arg_name, arg_type = argument.split(":", 1)
                    arguments.append((arg_name.strip(), c_type(arg_type)))
            functions[name] = Function(name, tuple(arguments), c_type(result or "()"))
    return functions


def header_text(root=ROOT):
    symbols, functions = production_symbols(root), rust_functions(root)
    missing = set(symbols) - functions.keys()
    if missing:
        raise IntegrationError(
            f"Production symbols have no unmangled Rust definition: {sorted(missing)}"
        )
    declarations = "\n".join(functions[name].declaration() for name in symbols)
    return (
        """// Generated by python scripts/ios_ffi.py generate. Do not edit by hand.
// Production ABI only; the archived native texture renderer is excluded.
// JSON inputs are borrowed NUL-terminated UTF-8. Returned strings are owned;
// release each with baka_string_free, including the result of baka_last_error.
// Errors are thread-local: read them on the calling OS thread. Engine pointers
// are process-local; release once after all in-flight calls have completed.
// Buffer lengths/layouts follow the Rust declarations and Dart typed bindings.
#ifndef BAKA_FFI_H
#define BAKA_FFI_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct BakaEngine BakaEngine;

"""
        + declarations
        + """

#ifdef __cplusplus
}
#endif
#endif
"""
    )


def swift_symbols_text(root=ROOT):
    lines = "\n".join(f'    "{name}",' for name in production_symbols(root))
    return (
        f"{SYMBOLS_BEGIN}\n  private let rustSymbols = [\n{lines}\n  ]\n{SYMBOLS_END}"
    )


def check_sources(root=ROOT, *, generate=False):
    expected_header = header_text(root)
    swift_file = root / SWIFT_TEST
    swift = swift_file.read_text(encoding="utf-8")
    pattern = re.compile(
        re.escape(SYMBOLS_BEGIN) + r".*?" + re.escape(SYMBOLS_END), re.DOTALL
    )
    if len(pattern.findall(swift)) != 1:
        raise IntegrationError(
            "RunnerTests needs exactly one generated ABI inventory block"
        )
    expected_swift = pattern.sub(lambda _: swift_symbols_text(root), swift)
    header_file = root / HEADER
    if generate:
        header_file.parent.mkdir(parents=True, exist_ok=True)
        header_file.write_text(expected_header, encoding="utf-8", newline="\n")
        swift_file.write_text(expected_swift, encoding="utf-8", newline="\n")
    elif (
        not header_file.is_file()
        or header_file.read_text(encoding="utf-8") != expected_header
        or swift != expected_swift
    ):
        raise IntegrationError(
            "ABI inventory drift; run python scripts/ios_ffi.py generate and review the diff"
        )
    return production_symbols(root)


def reject_archived(symbols):
    forbidden = sorted(s for s in symbols if s.startswith(ARCHIVED_PREFIXES))
    if forbidden:
        raise IntegrationError(f"Archived renderer entered the iOS ABI: {forbidden}")


def nm_symbols(output):
    # -gUj prints defined external names only. Object/archive headings and
    # diagnostics must never count as definitions.
    return {
        line.strip().removeprefix("_")
        for line in output.splitlines()
        if re.fullmatch(r"_baka_[A-Za-z0-9_]+", line.strip())
    }


def export_symbols(output):
    # dyld_info -exports entries start with an address, not a diagnostic/path.
    return set(
        re.findall(
            r"^\s*0x[0-9a-fA-F]+\s+(_baka_[A-Za-z0-9_]+)\b", output, re.MULTILINE
        )
    )


def require_symbols(actual, expected, context):
    reject_archived(actual)
    missing = set(expected) - set(actual)
    if missing:
        raise IntegrationError(
            f"{context}: missing ABI symbols: {', '.join(sorted(missing))}"
        )


def audit_archive(path, architectures, symbols, *, run=command_output, llvm_nm=None):
    actual_arches = run(["xcrun", "lipo", "-archs", path]).split()
    if set(actual_arches) != set(architectures):
        raise IntegrationError(f"{path}: expected {architectures}, got {actual_arches}")
    for arch in architectures:
        # Rust staticlibs can contain compiler-builtins LLVM bitcode newer than
        # Xcode's reader. Use the producing Rust toolchain for those archives;
        # final app Mach-O inspection continues to use Apple's tools.
        command = (
            [
                llvm_nm,
                f"--arch={arch}",
                "--defined-only",
                "--extern-only",
                "--just-symbol-name",
                path,
            ]
            if llvm_nm is not None
            else ["xcrun", "nm", "-arch", arch, "-gUj", path]
        )
        output = run(command)
        require_symbols(nm_symbols(output), symbols, f"{path} ({arch})")


def audit_app(app, symbols, *, run=command_output):
    import plistlib

    app = Path(app)
    info = plistlib.loads((app / "Info.plist").read_bytes())
    executable = info.get("CFBundleExecutable", "")
    if (
        not executable
        or Path(executable).name != executable
        or executable in (".", "..")
    ):
        raise IntegrationError("Invalid app executable name")
    binary = app / executable
    # This is deliberately the device Release gate, not a simulator/universal
    # union in which one slice could conceal a missing symbol in another.
    audit_archive(binary, ["arm64"], symbols, run=run)
    exports = run(["xcrun", "dyld_info", "-exports", binary])
    require_symbols(
        {s.removeprefix("_") for s in export_symbols(exports)}, symbols, "dyld exports"
    )
    return binary


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("check", "generate", "app"))
    parser.add_argument("path", nargs="?", type=Path)
    args = parser.parse_args()
    try:
        symbols = check_sources(generate=args.action == "generate")
        if args.action == "app":
            if args.path is None:
                parser.error("app requires the path to a device Release .app")
            audit_app(args.path, symbols)
        print(f"iOS FFI {args.action}: {len(symbols)} production symbols checked")
    except (IntegrationError, OSError, ValueError) as error:
        print(f"iOS FFI check failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
