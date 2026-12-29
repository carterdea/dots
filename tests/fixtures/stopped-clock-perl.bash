#!/bin/bash
if [[ "$1" == *CLOCK_MONOTONIC* && -e "$CI_TEST_CLOCK_MARKER" ]]; then
  exit 143
fi
exec "$CI_TEST_REAL_PERL" "$@"
