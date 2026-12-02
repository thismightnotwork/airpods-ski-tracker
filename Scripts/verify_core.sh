#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
swiftc -o /tmp/airpods-coretests AirPodsSkiTracker/Core/Metrics.swift AirPodsSkiTracker/Core/ReplayMath.swift AirPodsSkiTracker/Core/SkiMesh.swift Tests/main.swift
/tmp/airpods-coretests