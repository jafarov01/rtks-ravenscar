.PHONY: check build report

check:
	python3 -I analysis/offset_sim.py --selftest
	python3 -I code/ada-baseline/tools/test_analyze_trace.py
	python3 -I analysis/test_analysis.py

build:
	cd code/ada-baseline && gprbuild -p -P gee.gpr --relocate-build-tree="obj-linux-$$(uname -m)"
	$(MAKE) -C code/cpp-port

report:
	$(MAKE) -C technical-report

.PHONY: manifest
manifest:
	git ls-files -z -- code analysis | xargs -0 sha256sum > SHA256SUMS
