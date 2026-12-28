"""Build Swift unary methods from a compiled JSON FileDescriptorSet."""

import json
import subprocess
import sys
from pathlib import Path


def generate(files):
    source = next(f for f in files if f["name"] == "clinic.proto")
    package = source["package"]
    prefix = source["options"]["swiftPrefix"]
    lines = [
        "// Generated from clinic.proto by scripts/clinic-client.py. Do not edit.",
        "extension ClinicRPC {",
    ]
    names = set()
    types = {
        f".{package}.{m['name']}": prefix + m["name"] for m in source["messageType"]
    }
    for service in source["service"]:
        for method in service["method"]:
            name = method["name"]
            func = name[0].lower() + name[1:]
            if (
                func in names
                or method.get("clientStreaming")
                or method.get("serverStreaming")
            ):
                raise ValueError("Unsupported streaming or duplicate RPC " + name)
            names.add(func)
            request, reply = types[method["inputType"]], types[method["outputType"]]
            lines.extend(
                [
                    f"  func {func}(_ request: {request}) async throws -> {reply} {{",
                    f'    try await call("{package}.{service["name"]}/{name}", request)',
                    "  }",
                ]
            )
    if not names:
        raise ValueError("No clinic RPCs")
    return "\n".join(lines + ["}", ""])


if __name__ == "__main__":
    path = Path(sys.argv[1]).resolve()
    if path.suffix == ".proto":
        # Preserve the standalone generator command.
        buf = path.parents[3] / "contracts/node_modules/.bin/buf"
        image = json.loads(
            subprocess.check_output(
                [
                    buf,
                    "build",
                    path.name,
                    "--as-file-descriptor-set",
                    "-o",
                    "-#format=json",
                ],
                cwd=path.parent,
            )
        )
    else:
        image = json.loads(path.read_text())
    out = (
        Path(sys.argv[2])
        if len(sys.argv) > 2
        else Path("Sources/OpenHealthEMR/ClinicMethods.swift")
    )
    out.write_text(generate(image["file"]))
