#!/bin/bash
# Source from the build and feed scripts to use the same GitHub release origin.
CRA_RELEASE_REPOSITORY="${CRA_RELEASE_REPOSITORY:-VictorKildahl/cra}"
if [[ ! "$CRA_RELEASE_REPOSITORY" =~ ^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+$ ]] ||
   [[ "${CRA_RELEASE_REPOSITORY#*/}" = . || "${CRA_RELEASE_REPOSITORY#*/}" = .. ]]; then
  echo "CRA_RELEASE_REPOSITORY must be a GitHub owner/repository name" >&2
  return 1
fi
CRA_RELEASE_ROOT="https://github.com/$CRA_RELEASE_REPOSITORY/releases"
