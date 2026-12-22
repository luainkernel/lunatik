#!/bin/bash
#
# SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
# SPDX-License-Identifier: MIT OR GPL-2.0-only
#
# Sourced by tools/examples-run.sh: reads the metrics over the socket, bare and as an HTTP response.

load examples/cpuexporter/daemon spawn

bare=$(sudo timeout 10 socat -t 5 - ABSTRACT-CONNECT:cpuexporter <<< "" || true)
grep -q '^cpu_usage_idle{cpu="cpu' <<< "$bare" || fail "the socket cpuexporter answered no metric"

http=$(curl -sS -i --max-time 10 --abstract-unix-socket cpuexporter http://localhost/metrics)
grep -q '^HTTP/1.1 200 OK' <<< "$http" && grep -q '^cpu_usage_idle{cpu="cpu' <<< "$http" ||
	fail "GET /metrics got no metric"

echo "the socket cpuexporter answered the metrics, bare and to a GET /metrics"

