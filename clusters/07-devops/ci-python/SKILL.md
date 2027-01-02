---
name: ci-python
description: "Generates a standard Python GitHub Actions workflow with ruff linting and formatting, pytest with coverage, and gitleaks secret scanning, plus variants for requirements-only and no-test repos. Use when adding CI to a Python repo, creating a GitHub Actions workflow for a Python project, or when asked to 'set up Python CI'. Jython projects skip ruff and keep only the secret scan."
---
# ci-python

> **Status:** COMPLETE
> **Cluster:** 07-devops
> **Type:** instructional
> **Source:** archive session (pattern detected 8x)

## Description
Generates a standardised Python CI workflow: ruff lint and format, pytest with coverage,
and secret scanning.

Invoke when: adding CI to a Python repo, or when asked to create a GitHub Actions workflow
for a Python project.

## Context needed
- Python version support (default matrix: 3.9, 3.10, 3.11, 3.12)
- Whether the project has a test suite (`tests/` dir or `pytest` in dependencies)
- Whether coverage upload is needed (requires `CODECOV_TOKEN` secret)
- Whether the project is Jython-only (skip modern linters)

## What to do

Write `.github/workflows/ci.yml`:

```yaml
name: CI
on:
  pull_request:

jobs:
  checks:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          fetch-depth: 0
      - uses: actions/setup-python@6d4fd22b20465ccc0f7354476588e8df7c9ca0e0 # v7.1.0
        with:
          python-version: "3.12"
      - run: pip install ruff==0.17.3
      - run: ruff check .
      - run: ruff format --check --config 'include=["*.py", "*.pyi", "*.ipynb"]' .
      - uses: gitleaks/gitleaks-action@e0c47f4f8be36e29cdc102c57e68cb5cbf0e8d1e # v3.0.0
        if: ${{ !cancelled() }}
        env:
          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}

  test:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        python-version: ["3.9", "3.10", "3.11", "3.12"]
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - uses: actions/setup-python@6d4fd22b20465ccc0f7354476588e8df7c9ca0e0 # v7.1.0
        with:
          python-version: ${{ matrix.python-version }}
      - run: pip install -e ".[dev]"
      - run: pytest --cov --cov-report=xml
      - uses: codecov/codecov-action@84b928902c8a96b3233d9019a0c1384c2a593d32 # v7.2.0
        if: matrix.python-version == '3.12'
        with:
          token: ${{ secrets.CODECOV_TOKEN }}
```

Bump the Ruff pin deliberately, together with the pre-commit `rev`. The `include` setting keeps
`ruff format` off Python code blocks in Markdown. Adjust the version matrix and omit `codecov` if not needed.

The workflow runs on pull requests only, and short jobs share one job, because GitHub bills
private repos a full minute per job. Require pull requests to be up to date with `main`. If
anyone can push to `main` directly, add `push: branches: [main]`, or those commits go unchecked.

## Variant selection

Three templates are available — pick the one that matches the project:

| Template | When to use |
|----------|-------------|
| `ci.yml` (above) | Project has `pyproject.toml` with `[project.optional-dependencies]` dev group; test suite exists |
| `ci-requirements-only.yml` | Dependencies in `requirements.txt`; test suite exists |
| `ci-no-tests.yml` | No test suite yet — lint + secret scan only |

Copy the chosen template to `.github/workflows/ci.yml` in the target project.

## Jython exception

Jython projects (e.g. Burp Suite extensions compiled against Jython) must **not** use
ruff. It does not support Jython-compatible Python syntax, and will
raise `SyntaxError` on Jython-only constructs. For Jython projects:

1. Skip the lint job entirely, or replace it with `pycodestyle` or a manual review note
2. Keep the secret-scan job — gitleaks is language-agnostic
3. For the test job: Jython projects typically can't run under CPython; omit pytest
4. A minimal Jython CI is just secret-scan:

```yaml
# .github/workflows/ci.yml (Jython — no lint, no pytest)
name: CI
on: pull_request
jobs:
  secret-scan:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          fetch-depth: 0
      - uses: gitleaks/gitleaks-action@e0c47f4f8be36e29cdc102c57e68cb5cbf0e8d1e # v3.0.0
        env:
          GITHUB_TOKEN: ${{ secrets.GITHUB_TOKEN }}
```

## Gotchas
- Jython Burp extensions — do not add ruff; use Jython-only config above
- Coverage upload requires `CODECOV_TOKEN` set as a GitHub Actions secret
- Some projects use `requirements.txt` rather than `pyproject.toml` — use `ci-requirements-only.yml`
- Pylint `too-many-locals` and unused import errors will fail CI if not pre-fixed — run the `py-lint` gate (`lint-gate.sh`) locally before pushing

## Suggested scripts
- `ci-no-tests.yml` — variant for projects without a test suite
- `ci-requirements-only.yml` — variant for `requirements.txt`-only projects
