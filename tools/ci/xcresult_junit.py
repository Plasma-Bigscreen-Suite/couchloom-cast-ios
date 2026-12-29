#!/usr/bin/env python3
"""Turn the test results of an .xcresult bundle into JUnit XML.

    xcresult_junit.py RESULT.xcresult OUT.xml

Reads `xcrun xcresulttool get test-results tests`. Fails when the bundle holds no test case, so a
run that tested nothing never looks like a pass.
"""

import json
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

CONTAINERS = {"Unit test bundle", "UI test bundle", "Test Suite"}
NOT_FAILED = ("Passed", "Skipped", "Expected Failure")


def seconds(node: dict) -> float:
    if isinstance(node.get("durationInSeconds"), (int, float)):
        return float(node["durationInSeconds"])
    match = re.match(r"([\d.,]+)\s*s", str(node.get("duration", "")))
    return float(match.group(1).replace(",", ".")) if match else 0.0


def messages(node: dict) -> list[str]:
    found = []
    for child in node.get("children", []):
        if child.get("nodeType") == "Failure Message":
            found.append(child.get("name", ""))
        found.extend(messages(child))
    return found


def cases(node: dict, path: list[str], out: list[dict]) -> None:
    kind = node.get("nodeType")
    if kind == "Test Case":
        out.append(
            {
                "classname": ".".join(path) or "tests",
                "name": node.get("name", "?"),
                "time": seconds(node),
                "result": node.get("result", "unknown"),
                "messages": messages(node),
            }
        )
        return
    here = path + [node.get("name", "?")] if kind in CONTAINERS else path
    for child in node.get("children", []):
        cases(child, here, out)


def render(found: list[dict], name: str) -> ET.Element:
    failed = [case for case in found if case["result"] not in NOT_FAILED]
    skipped = [case for case in found if case["result"] == "Skipped"]
    suite = ET.Element(
        "testsuite",
        name=name,
        tests=str(len(found)),
        failures=str(len(failed)),
        errors="0",
        skipped=str(len(skipped)),
        time=f"{sum(case['time'] for case in found):.3f}",
    )
    for case in found:
        element = ET.SubElement(
            suite, "testcase", classname=case["classname"], name=case["name"], time=f"{case['time']:.3f}"
        )
        if case["result"] == "Skipped":
            ET.SubElement(element, "skipped", message="; ".join(case["messages"]))
        elif case["result"] not in NOT_FAILED:
            text = "\n".join(case["messages"]) or f"result: {case['result']}"
            ET.SubElement(element, "failure", message=text.splitlines()[0][:300]).text = text
    root = ET.Element("testsuites")
    root.append(suite)
    return root


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    bundle, out = argv[1], argv[2]
    raw = subprocess.run(
        ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", bundle],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    found: list[dict] = []
    for node in json.loads(raw).get("testNodes", []):
        cases(node, [], found)
    if not found:
        print(f"{bundle} holds no test case", file=sys.stderr)
        return 1
    ET.ElementTree(render(found, bundle.rsplit("/", 1)[-1])).write(out, encoding="utf-8", xml_declaration=True)
    for case in found:
        print(f"{case['result']:<8} {case['classname']} {case['name']}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
