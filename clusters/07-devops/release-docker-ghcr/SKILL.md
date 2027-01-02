---
name: release-docker-ghcr
description: "Publishes Docker images to GitHub Container Registry from a GitHub Actions workflow that tests the image before pushing and tags it with the release version, and covers the README Docker section. Use when cutting a release that needs a container image, or when asked to 'publish to GHCR', 'build and push the Docker image', or 'add Docker deployment instructions'. Part of releasing; start with release."
---
# release-docker-ghcr

> **Status:** COMPLETE
> **Cluster:** 07-devops
> **Type:** instructional

## Description
Publishes a Docker image to GitHub Container Registry (GHCR) from GitHub Actions, using the
official `docker/*` actions and the job's own `GITHUB_TOKEN`. The image is built from the
release tag, tested, and only then pushed.

Invoke when: cutting a release that needs a container image, asked to "publish to GHCR",
"build and push the Docker image", or "add Docker deployment instructions".

## Context needed
- The `Dockerfile` path, and any GPU variant
- A smoke command that exits 0 when the image works (for a server, start it and probe it)
- How releases are cut (see `release`)

## Workflow example

Save as `.github/workflows/docker.yml` and change the smoke command.

```yaml
name: Publish image

on:
  release:
    types: [published]
  workflow_call:
    inputs:
      tag:
        required: true
        type: string

permissions: {}

jobs:
  image:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      packages: write
    env:
      TAG: ${{ inputs.tag || github.event.release.tag_name }}
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          ref: ${{ env.TAG }}
          persist-credentials: false
      - uses: docker/setup-buildx-action@f87e5991a6d7451dcb8d9637bfbc97413f497069 # v4.4.1
      - uses: docker/build-push-action@c3c9e263c25d99ce0380d002d59b67737d91b0dc # v7.4.0
        with:
          context: . # the checked-out tag, not the ref that started the run
          load: true
          tags: candidate
      - name: Smoke test
        run: docker run --rm candidate --version
      - uses: docker/login-action@8aa5831fb8d48d8f76594c7ddde61ae58019f550 # v4.8.0
        with:
          registry: ghcr.io
          username: ${{ github.actor }}
          password: ${{ secrets.GITHUB_TOKEN }}
      - id: meta
        uses: docker/metadata-action@dc802804100637a589fabce1cb79ff13a1411302 # v6.2.0
        with:
          images: ghcr.io/${{ github.repository }}
          tags: |
            type=raw,value=${{ env.TAG }}
            type=raw,value=latest,enable=${{ !github.event.release.prerelease && !contains(env.TAG, '-') }}
      - uses: docker/build-push-action@c3c9e263c25d99ce0380d002d59b67737d91b0dc # v7.4.0
        with:
          context: .
          push: true
          tags: ${{ steps.meta.outputs.tags }}
          labels: ${{ steps.meta.outputs.labels }}
```

A release created with `GITHUB_TOKEN`, as release-please does, does not start other
workflows. Call this one from the release workflow instead:

```yaml
  image:
    needs: release-please # which must expose release_created and tag_name as job outputs
    if: needs.release-please.outputs.release_created == 'true'
    permissions:
      contents: read
      packages: write
    uses: ./.github/workflows/docker.yml
    with:
      tag: ${{ needs.release-please.outputs.tag_name }}
```

`latest` moves only for a full release whose tag has no `-`, because `workflow_call` does not
carry the release's prerelease flag. Adjust if your tags are prefixed, such as `pkg-v1.2.3`.

## README Docker section

Add or update `## Docker` with the versioned commands, through a PR:

```bash
docker pull ghcr.io/owner/repo:vX.Y.Z
docker run --rm ghcr.io/owner/repo:vX.Y.Z
```

## Gotchas
- **First push makes the package private.** Change its visibility in the package settings if
  public access is needed.
- **GPU variant:** repeat the job with `file: Dockerfile.gpu` and a `-gpu` tag suffix. Hosted
  runners have no GPU, so the smoke test must not need one.
- **Refresh the pinned SHAs** with Dependabot (`package-ecosystem: github-actions`).

## Related skills

- `release`: publish the image as part of the release
- `release-readme-pin`: pins git clone and pip install refs; Docker pull refs are handled here
