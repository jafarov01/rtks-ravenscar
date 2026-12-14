# Linux build of the C++17 application, calibration tools and tests.
CXX      ?= g++
CXXFLAGS ?= -std=c++17 -O2 -Wall -Wextra -Wpedantic
# -O2 for the application, as for the Ada baseline (gee.gpr). The workload
# is the only exception: -O0, so that nothing deletes the computation.
BUILD := build

all: $(BUILD)/calibrate $(BUILD)/trace_demo $(BUILD)/test_rt $(BUILD)/rtks_app $(BUILD)/rtks_app_dbg $(BUILD)/liballoc_guard_preload.so $(BUILD)/e3

$(BUILD)/whetstone.o: src/whetstone.cpp src/whetstone.hpp | $(BUILD)
	$(CXX) $(CXXFLAGS) -O0 -c $< -o $@
$(BUILD)/trace.o: src/trace.cpp src/trace.hpp | $(BUILD)
	$(CXX) $(CXXFLAGS) -c $< -o $@
$(BUILD)/calibrate: tools/calibrate.cpp $(BUILD)/whetstone.o $(BUILD)/trace.o
	$(CXX) $(CXXFLAGS) $^ -o $@
$(BUILD)/trace_demo: tests/trace_demo.cpp $(BUILD)/trace.o
	$(CXX) $(CXXFLAGS) $^ -o $@
$(BUILD)/rt.o: src/rt.cpp src/rt.hpp | $(BUILD)
	$(CXX) $(CXXFLAGS) -c $< -o $@
$(BUILD)/test_rt: tests/test_rt.cpp $(BUILD)/rt_dbg.o
	$(CXX) $(CXXFLAGS) -pthread $^ -o $@
$(BUILD)/alloc_guard.o: src/alloc_guard.cpp src/alloc_guard.hpp | $(BUILD)
	$(CXX) $(CXXFLAGS) -c $< -o $@
$(BUILD)/rt_dbg.o: src/rt.cpp src/rt.hpp | $(BUILD)
	$(CXX) $(CXXFLAGS) -DRT_DETECT_BLOCKING -c $< -o $@
$(BUILD)/rtks_app: src/app.cpp src/protected_objects.hpp $(BUILD)/rt.o $(BUILD)/trace.o $(BUILD)/whetstone.o $(BUILD)/alloc_guard.o
	$(CXX) $(CXXFLAGS) -pthread src/app.cpp $(BUILD)/rt.o $(BUILD)/trace.o $(BUILD)/whetstone.o $(BUILD)/alloc_guard.o -o $@
# Debug build with the mirror of pragma Detect_Blocking (E1 only; the measured
# binary is rtks_app, without the per-lock bookkeeping)
$(BUILD)/rtks_app_dbg: src/app.cpp src/protected_objects.hpp $(BUILD)/rt_dbg.o $(BUILD)/trace.o $(BUILD)/whetstone.o $(BUILD)/alloc_guard.o
	$(CXX) $(CXXFLAGS) -pthread src/app.cpp $(BUILD)/rt_dbg.o $(BUILD)/trace.o $(BUILD)/whetstone.o $(BUILD)/alloc_guard.o -o $@
$(BUILD)/liballoc_guard_preload.so: src/alloc_guard.cpp tests/alloc_guard_preload.cpp src/alloc_guard.hpp | $(BUILD)
	$(CXX) $(CXXFLAGS) -shared -fPIC src/alloc_guard.cpp tests/alloc_guard_preload.cpp -o $@
$(BUILD)/e3: tools/e3.cpp $(BUILD)/rt.o $(BUILD)/trace.o
	$(CXX) $(CXXFLAGS) -pthread $^ -o $@
$(BUILD):
	mkdir -p $(BUILD)

test: all
	tests/run_tests.sh

clean:
	rm -rf $(BUILD)
.PHONY: all test clean
