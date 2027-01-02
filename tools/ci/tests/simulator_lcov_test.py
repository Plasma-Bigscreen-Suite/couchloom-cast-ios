#!/usr/bin/env python3
"""Checks what tools/ci/simulator_lcov.py keeps of llvm-cov's output."""

import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from simulator_lcov import keep  # noqa: E402


def lcov(path: str, *lines: str) -> str:
    return "\n".join([f"SF:{path}", *lines, "end_of_record"]) + "\n"


class Keep(unittest.TestCase):
    def test_only_the_sources_with_their_path_in_the_repository(self) -> None:
        text = lcov("/repo/Sources/A.swift", "DA:1,2") + lcov("/repo/Tests/B.swift", "DA:1,2")
        self.assertEqual(keep(text, "/repo"), lcov("Sources/A.swift", "DA:1,2"))


if __name__ == "__main__":
    unittest.main()
