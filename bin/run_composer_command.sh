#!/usr/bin/env bash
set -euo pipefail

EXPECTED_SUBCOMMAND="${1:?expected subcommand required}"
: "${COMPOSER_COMMAND_STRING:?COMPOSER_COMMAND_STRING not set}"

# `read -ra` splits on $IFS only; it does not expand $vars, run command
# substitutions, honour quoting, or perform globbing. Every shell metacharacter
# in the payload therefore stays as a literal byte inside its token.
read -ra TOKENS <<< "${COMPOSER_COMMAND_STRING}"

# Reject tokens containing characters that have no business
# appearing in a Composer package name, version constraint, or flag.
SAFE_TOKEN_RE='^[A-Za-z0-9._:/@^+|=~*,<>!-]+$'

# The payload may chain commands with a standalone `&&` token, e.g.
# `composer require a/b --no-update && composer require --dev c/d --no-update`.
# We split on that token ourselves and validate each segment separately;
# `&&` is never handed to a shell.
SEGMENT_STARTS=()
SEGMENT_LENGTHS=()

validate_segment() {
    local start="$1" length="$2"

    if [[ "${length}" -lt 2 ]]; then
        echo "::error ::composer command must contain at least a binary and a subcommand"
        exit 1
    fi

    if [[ "${TOKENS[start]}" != "composer" ]]; then
        echo "::error ::composer command must start with 'composer', got '${TOKENS[start]}'"
        exit 1
    fi

    if [[ "${TOKENS[start + 1]}" != "${EXPECTED_SUBCOMMAND}" ]]; then
        echo "::error ::composer subcommand must be '${EXPECTED_SUBCOMMAND}', got '${TOKENS[start + 1]}'"
        exit 1
    fi

    SEGMENT_STARTS+=("${start}")
    SEGMENT_LENGTHS+=("${length}")
}

segment_start=0
for i in "${!TOKENS[@]}"; do
    token="${TOKENS[i]}"
    if [[ "${token}" == "&&" ]]; then
        validate_segment "${segment_start}" "$((i - segment_start))"
        segment_start=$((i + 1))
        continue
    fi
    if [[ ! "${token}" =~ ${SAFE_TOKEN_RE} ]]; then
        echo "::error ::composer command token '${token}' contains disallowed characters"
        exit 1
    fi
done
validate_segment "${segment_start}" "$((${#TOKENS[@]} - segment_start))"

set -x
# Argv-form execution: bash passes each array element as one argv entry with
# no further parsing, so metacharacters inside a token reach Composer as
# literal string data rather than as shell syntax. `set -e` stops the chain
# at the first failing command, matching `&&` semantics.
for i in "${!SEGMENT_STARTS[@]}"; do
    composer "${TOKENS[@]:SEGMENT_STARTS[i] + 1:SEGMENT_LENGTHS[i] - 1}"
done
