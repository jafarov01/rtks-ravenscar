.PHONY: all clean check final
all:
	tectonic main.tex > main.log 2>&1 || { cat main.log; exit 1; }
check: all
	@pdfinfo main.pdf | awk '/^Pages:/ {print; ok=($$2>=8 && $$2<=10)} END {exit !ok}'
	@! grep -Ei 'Overfull|undefined references|Citation .* undefined|Missing character' main.log
final: check
	@test -s results.tex || { echo "Missing dedicated-host results"; exit 1; }
	@! grep -v '^\\IfFileExists' main.tex | grep -nE '\\pending\{|Working draft|measurements .*outstanding|Development evidence and analytical predictions only'
	@! pdftotext main.pdf - | grep -Ei 'Pending\.|Working draft|REHEARSAL ONLY|Invalid timing data|\?\?'
	@echo "Mechanical checks passed. Verify the conclusions and authorship before delivery."
clean:
	rm -f main.aux main.bbl main.blg main.out main.log comment.cut
