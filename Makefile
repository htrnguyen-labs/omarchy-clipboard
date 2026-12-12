PYTHON ?= python3
NODE ?= node
OMARCHY ?= omarchy
OMARCHY_SHELL ?= $(if $(OMARCHY_PATH),$(OMARCHY_PATH)/shell,/usr/share/omarchy/shell)

.PHONY: check syntax lint typecheck test validate

check: syntax lint typecheck test validate

syntax:
	$(NODE) --check ClipboardHistory.js
	$(NODE) --check StreamGuard.js
	$(NODE) --check test_history.js
	$(NODE) --check test_stream_guard.js
	$(PYTHON) -c 'from pathlib import Path; files = ("clipboard-state", "test_state.py"); [compile(Path(f).read_text(), f, "exec") for f in files]'
	$(PYTHON) -c 'import json; json.load(open("manifest.json", encoding="utf-8"))'
	bash -n capture.sh

lint:
	ruff check clipboard-state test_state.py
	shellcheck capture.sh
	qmllint -I "$(OMARCHY_SHELL)" *.qml

typecheck:
	pyright
	tsc --project tsconfig.json

test:
	./test_state.py
	$(NODE) test_history.js
	$(NODE) test_stream_guard.js

validate:
	$(OMARCHY) plugin validate .
