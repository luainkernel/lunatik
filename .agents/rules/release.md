---
paths:
  - "**/lunatik.h"
  - "**/.github/workflows/doc.yml"
---

# Releases

A release is declared in `lunatik.h`, by `LUNATIK_VERSION_MAJOR_N` and `LUNATIK_VERSION_MINOR_N`,
which every module carries as its `MODULE_VERSION` and `lunatik -V` prints, and is named `Lunatik
<tag>`, as its announcement is, `[ANN] Lunatik <tag> released`. Publishing one runs
`.github/workflows/doc.yml` on the `release` event, which builds the site,
luainkernel.github.io/lunatik: the newest release of each line from 5.0, the highest at its root and
each other one under its version, `5.0/`, and master under `master/`. Once pages deploys, the root's
footer names the release and links every other version's pages:

    curl -s https://luainkernel.github.io/lunatik/ | grep -oE 'Lunatik [0-9.]+ ·|<a href="[^"]*">[^<]* docs</a>'

