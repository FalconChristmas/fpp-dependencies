#!/bin/bash

set -e

. ../env.sh

# For drogon's compressed responses.
cmake_install brotli brotli/build-mac -DBROTLI_DISABLE_TESTS=ON
