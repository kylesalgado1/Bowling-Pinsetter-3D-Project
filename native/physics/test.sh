#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p ../target
"${CXX:-c++}" -std=c++20 -O3 -Wall -Wextra -Wpedantic -Werror motor_test.cpp -o ../target/gs_motor_test
../target/gs_motor_test
"${CXX:-c++}" -std=c++20 -O3 -Wall -Wextra -Wpedantic -Werror chain_test.cpp -o ../target/gs_chain_test
../target/gs_chain_test
"${CXX:-c++}" -std=c++20 -O3 -Wall -Wextra -Wpedantic -Werror ball_test.cpp -o ../target/gs_ball_test
../target/gs_ball_test
