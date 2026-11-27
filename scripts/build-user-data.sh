#!/bin/bash
# Embeds app/index.html and app/styles.css into scripts/user-data.sh, then
# embeds that user data into infrastructure/cloudformation.yaml, so every
# instance gets an identical copy of the app at boot.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PY'
tpl = open("scripts/user-data.template.sh").read()
out = (tpl.replace("__INDEX_HTML__", open("app/index.html").read().rstrip("\n"))
          .replace("__STYLES_CSS__", open("app/styles.css").read().rstrip("\n")))
open("scripts/user-data.sh", "w").write(out)
size = len(out.encode())
print(f"scripts/user-data.sh written ({size} bytes, EC2 limit is 16384)")
assert size < 16384, "user data is over the 16 KB EC2 limit"

cfn = open("infrastructure/cloudformation.template.yaml").read()
indented = "\n".join(("            " + l) if l else "" for l in out.rstrip("\n").split("\n"))
open("infrastructure/cloudformation.yaml", "w").write(cfn.replace("__USER_DATA__", indented))
print("infrastructure/cloudformation.yaml written")
PY
