#!/usr/bin/env bash
# Runs a command; if it fails, turns its output into a GitHub annotation so the
# error can be read from the public API without logging in.
# usage: tool/ci_step.sh "Title" command args...
title="$1"; shift
out=$("$@" 2>&1); code=$?
echo "$out"
if [ $code -ne 0 ]; then
  msg=$(echo "$out" | grep -v '^\s*$' | tail -c 30000)
  msg="${msg//'%'/'%25'}"; msg="${msg//$'\r'/'%0D'}"; msg="${msg//$'\n'/'%0A'}"
  echo "::error title=$title::$msg"
fi
exit $code
