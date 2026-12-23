"""Baseline scaffold smoke test for RouteWise v2 backend (Task 2.1)."""

import app


def test_backend_package_version() -> None:
    assert app.__version__ == "0.1.0"
