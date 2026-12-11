#!/usr/bin/env python3
"""Select a compatible iOS Simulator runtime/device-type pair for xcodebuild."""

import json
import re
import subprocess
import sys


def version_key(value):
    parts = [int(part) for part in re.findall(r"\d+", value or "0")[:3]]
    return tuple((parts + [0, 0, 0])[:3])


def command_output(command):
    return subprocess.check_output(command, text=True, stderr=subprocess.STDOUT)


def simulator_sdk_version():
    output = command_output(["xcodebuild", "-showsdks"])
    versions = re.findall(r"-sdk\s+iphonesimulator(\d+(?:\.\d+)*)", output, re.IGNORECASE)
    if not versions:
        raise RuntimeError("xcodebuild did not report an iOS Simulator SDK")
    return max(versions, key=version_key)


def available_ios_runtimes():
    output = command_output(["xcrun", "simctl", "list", "-j", "runtimes"])
    runtimes = json.loads(output).get("runtimes", [])
    result = []
    for runtime in runtimes:
        identifier = runtime.get("identifier", "")
        platform = runtime.get("platform", "")
        is_ios = platform == "iOS" or identifier.startswith("com.apple.CoreSimulator.SimRuntime.iOS-")
        if "isAvailable" in runtime:
            available = bool(runtime.get("isAvailable"))
        else:
            available = not str(runtime.get("availability", "(available)")).startswith("(unavailable")
        if is_ios and available:
            result.append(runtime)
    return result


def device_sort_key(device):
    name = device.get("name", "")
    generation_match = re.search(r"iPhone\s+(\d+)", name)
    generation = int(generation_match.group(1)) if generation_match else 0
    lowered = name.lower()
    if "pro max" in lowered:
        rank = 3
    elif "pro" in lowered:
        rank = 2
    elif "plus" in lowered:
        rank = 1
    elif "mini" in lowered:
        rank = -1
    else:
        rank = 0
    return (generation, rank, name)


def compatible_runtime_and_device():
    sdk_version = version_key(simulator_sdk_version())
    candidates = []
    for runtime in available_ios_runtimes():
        runtime_version = version_key(runtime.get("version", ""))
        if runtime_version > sdk_version:
            continue
        devices = [
            device for device in runtime.get("supportedDeviceTypes", [])
            if device.get("productFamily") == "iPhone"
            and device.get("name", "").startswith("iPhone")
            and "duo" not in device.get("name", "").lower()
        ]
        if devices:
            candidates.append((runtime, max(devices, key=device_sort_key)))
    if not candidates:
        return None
    runtime, device = max(candidates, key=lambda pair: version_key(pair[0].get("version", "")))
    return runtime, device


def main():
    try:
        selected = compatible_runtime_and_device()
    except (RuntimeError, subprocess.CalledProcessError, json.JSONDecodeError) as error:
        print("failed to inspect iOS Simulators: %s" % error, file=sys.stderr)
        return 1
    if selected is None:
        print("no compatible installed iOS Simulator runtime/device type pair", file=sys.stderr)
        return 2
    runtime, device = selected
    print(runtime["identifier"], device["identifier"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
