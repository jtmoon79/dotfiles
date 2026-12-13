#!/usr/bin/env bash
#
# edit $1, presuming it was stored using `blob64-store.sh`, using $EDITOR

set -euo pipefail

if [[ ${#} -lt 1  ]]; then
    bname=$(basename -- "${0}")
    echo "usage:

    ${bname} file [passphrase]

    A passphrase is read from the optional passphrase file or STDIN.

    The passed file must be an encrypted blob64 file.

    Uses \$EDITOR for editing.

about:

    ${bname} wraps the work of calling

        1. blob64-restore.sh my-encrypted-data.blob64 > my-unencrypted-data
        2. \$EDITOR my-unencrypted-data
        3. blob64-store.sh my-encrypted-data.blob64 < my-unencrypted-data
        4. rm my-unencrypted-data

    into a single command, and handles intermediary temporary files.

examples:

interactive decryption:

    ${bname} /tmp/my-encrypted-data.blob64

non-interactive decryption:

    echo -n 'passw0rd' | ${bname} /tmp/my-encrypted-data.blob64

    ${bname} /tmp/my-encrypted-data.blob64 /tmp/passphrase.tmp" >&2
    exit 1
fi

if [[ ! "${EDITOR+x}" ]]; then
    if command -v nano &>/dev/null; then
        export EDITOR=nano
    else
        echo "ERROR \$EDITOR is not set and nano is not available" >&2
        exit 1
    fi
fi
readonly EDITOR

for prog in mktemp shred; do
    if ! command -v "${prog}" &>/dev/null; then
        echo "ERROR required program '${prog}' is not available" >&2
        exit 1
    fi
done

TMPFILE1=$(mktemp -q)
TMPFILE2=$(mktemp -q)
TMPFILE3=$(mktemp -q)
readonly TMPFILE1 TMPFILE2 TMPFILE3

function exit_ () {
    # throwaway remaining STDIN
    read -t0 -s _ || true
    if which shred &>/dev/null; then
        shred -z -- "${TMPFILE1}" "${TMPFILE2}" "${TMPFILE3}"
    fi
    rm -f -- "${TMPFILE1}" "${TMPFILE2}" "${TMPFILE3}"
}
trap exit_ EXIT

BLOB=${1}
RESTORE=$(dirname -- "${0}")/blob64-restore.sh
STORE=$(dirname -- "${0}")/blob64-store.sh
readonly BLOB
readonly RESTORE
readonly STORE
input=

if [[ "${BLOB64_DEBUG+x}" ]]; then
    set -x
fi

if [[ ${#} -le 1 ]]; then
    # TODO: this should allow for using the gpg interactive dialog
    #       when the user does not pass a passphrase file on STDIN nor a passphrase file argument
    read -t1 -s input || true
    # "drain" remaining stdin buffer
    while read -s _IGNORE_DATA; do true; done
    unset _IGNORE_DATA
    if [[ -z "${input}" ]]; then
        echo "ERROR passphrase passed on STDIN is empty" >&2
        echo "      did you mean to pass a passphrase file as the second argument?" >&2
        exit 1
    fi
fi

if [[ -z "${input-}" ]]; then
    echo "${PS4-}${RESTORE} ${*} > ${TMPFILE1}" >&2
    "${RESTORE}" "${@}" > "${TMPFILE1}"
else
    (
        set +x
        echo -n "${input}"
    ) | (
        set -euo pipefail
        echo "${PS4-}${RESTORE} ${*} > ${TMPFILE1}" >&2
        "${RESTORE}" "${@}" > "${TMPFILE1}"
    )
    while read -s _IGNORE_DATA; do true; done
    unset _IGNORE_DATA
fi

echo "${PS4-}${EDITOR} ${TMPFILE1}" >&2
"${EDITOR}" "${TMPFILE1}"

if [[ ! -r "${TMPFILE1}" ]]; then
    echo "ERROR temporary file for editing ${TMPFILE1} was lost; EDITOR '${EDITOR}'" >&2
    exit 1
fi

if [[ ${#} -gt 1 ]]; then
    echo "${PS4-}${STORE} ${TMPFILE2} ${2} < ${TMPFILE1}" >&2
    "${STORE}" "${TMPFILE2}" "${2}" < "${TMPFILE1}"
else
    # user passed password via STDIN, temporarily store it in a file
    # this way the user doesn't have to type it the gpg dialog
    # XXX: how to obscure this from list of process command lines?
    echo -n "${input}" > "${TMPFILE3}"
    echo "${PS4-}cat ${TMPFILE1} | ${STORE} ${TMPFILE2} ${TMPFILE3}" >&2
    cat "${TMPFILE1}" | "${STORE}" "${TMPFILE2}" "${TMPFILE3}"
fi

mv -v "${TMPFILE2}" "${BLOB}"
