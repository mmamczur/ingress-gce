#!/usr/bin/env bash

# Copyright 2026 The Kubernetes Authors.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

set -o errexit
set -o nounset
set -o pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." &> /dev/null && pwd -P)"
cd "${REPO_ROOT}"

DRY_RUN="${DRY_RUN:-true}"
CONFIRM="${CONFIRM:-false}"
FORCE_BRANCH="${FORCE_BRANCH:-}"
REMOTE="${REMOTE:-origin}"
EOL_FILE="EOL-branch"

# Determine branch name (GitHub Actions checks out a detached HEAD on push,
# so the workflow passes FORCE_BRANCH=${{ github.ref_name }}).
if [[ -n "${FORCE_BRANCH}" ]]; then
    echo "Using forced branch name: ${FORCE_BRANCH}"
    BRANCH_NAME="${FORCE_BRANCH}"
else
    BRANCH_NAME="$(git rev-parse --abbrev-ref HEAD)"
fi

echo "Current branch: ${BRANCH_NAME}"

# Skip tagging on branches marked as EOL.
if [[ -e "${EOL_FILE}" ]]; then
    echo "Branch ${BRANCH_NAME} is marked as EOL (${EOL_FILE} exists); skipping auto-tag."
    exit 0
fi

# Derive minor version directly from release-1.<MINOR> (also excludes e.g. release-1000.1).
if [[ "${BRANCH_NAME}" =~ ^release-1\.([0-9]+)$ ]]; then
    MINOR="${BASH_REMATCH[1]}"
else
    echo "ERROR: This script must only be run on a release-1.X branch (got '${BRANCH_NAME}')."
    exit 1
fi

TAG_PREFIX="v1.${MINOR}."
TAG_REGEX="^v1\.${MINOR}\.([0-9]+)$"
echo "Target tag prefix: ${TAG_PREFIX}"

# Fetch tags from remote so we have the full set before calculating the next patch.
echo "Fetching tags from ${REMOTE}..."
git fetch "${REMOTE}" --tags --force

# Skip if HEAD already has a matching v1.<MINOR>.<PATCH> tag (e.g. manual re-runs).
while IFS= read -r existing_tag; do
    if [[ "${existing_tag}" =~ ${TAG_REGEX} ]]; then
        echo "HEAD is already tagged with ${existing_tag}; skipping."
        exit 0
    fi
done < <(git tag --points-at HEAD --list "${TAG_PREFIX}*")

# Find the highest existing numeric patch version for this release branch.
LARGEST_PATCH=-1
while IFS= read -r tag; do
    if [[ "${tag}" =~ ${TAG_REGEX} ]]; then
        patch=$((10#${BASH_REMATCH[1]}))
        if (( patch > LARGEST_PATCH )); then
            LARGEST_PATCH=${patch}
        fi
    fi
done < <(git tag --list "${TAG_PREFIX}*")

NEW_PATCH=$((LARGEST_PATCH + 1))
NEW_TAG="${TAG_PREFIX}${NEW_PATCH}"
HEAD_SHA="$(git rev-parse --short HEAD)"
echo "Calculated new tag: ${NEW_TAG}"
echo ""
echo "Target commit:"
git show --no-patch HEAD
echo ""

if [[ "${DRY_RUN}" != "false" ]]; then
    echo "DRY RUN (DRY_RUN=${DRY_RUN}): Skipping tag creation and push."
    echo "To create the tag, run with DRY_RUN=false"
    exit 0
fi

if [[ "${CONFIRM}" != "true" ]]; then
    read -r -p "Do you want to add tag ${NEW_TAG} to commit ${HEAD_SHA} and push to ${REMOTE}? [y/N] " reply || reply=""
    if [[ ! "${reply}" =~ ^[Yy]$ ]]; then
        echo "Aborted. (Set CONFIRM=true to skip this prompt.)"
        exit 0
    fi
fi

echo "Creating annotated tag ${NEW_TAG}..."
git tag -a "${NEW_TAG}" -m "${NEW_TAG}"

echo "Pushing tag ${NEW_TAG} to ${REMOTE}..."
git push "${REMOTE}" "${NEW_TAG}"

echo "Successfully created and pushed tag ${NEW_TAG}"
