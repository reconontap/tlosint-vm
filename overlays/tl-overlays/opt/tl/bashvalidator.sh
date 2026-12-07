#!/usr/bin/env bash
#
# bashvalidator.sh — SMTP-level e-mail validator (OSINT course tool)
# ---------------------------------------------------------------------------
# Verifies e-mail addresses at the mail-server level using MX lookup + a live
# SMTP conversation: banner -> EHLO -> VRFY -> EXPN -> MAIL FROM / RCPT TO,
# plus a catch-all probe to avoid false positives. Dependency-free (uses bash
# /dev/tcp); optional STARTTLS via openssl (SMTP_TLS=1).
#
# ⚠ LEGAL / ETHICS: This is an ACTIVE technique (not passive OSINT). VRFY/EXPN
#   and RCPT-TO probing touch the target's mail server, are logged, and may be
#   rate-limited, blocked, or blacklisted. Only run it against domains you own
#   or are explicitly authorized to test. Keep concurrency LOW (default 3) and
#   do NOT use it for bulk harvesting. Outbound TCP/25 is often blocked by ISPs.
#
# Usage:   ./bashvalidator.sh emails.txt        # one e-mail per line
# Tuning (env):
#   HELO_HOST   EHLO hostname            (default mail.example.com)
#   MAIL_FROM   envelope sender          (default verify@example.com)
#   TIMEOUT     per-read timeout, sec    (default 8)
#   JOBS        concurrency              (default 3  — keep it low!)
#   DELAY       polite delay per probe   (default 1)
#   SMTP_PORT   port                     (default 25)
#   SMTP_TLS    1 = STARTTLS via openssl (default 0)
#   FORCE_HOST  skip MX, hit this host   (testing / a specific server)
#   VERBOSE     1 = print full SMTP transcript
# ---------------------------------------------------------------------------
set -u

HELO_HOST="${HELO_HOST:-mail.example.com}"
MAIL_FROM="${MAIL_FROM:-verify@example.com}"
TIMEOUT="${TIMEOUT:-8}"
JOBS="${JOBS:-3}"
DELAY="${DELAY:-1}"
SMTP_PORT="${SMTP_PORT:-25}"
SMTP_TLS="${SMTP_TLS:-0}"
FORCE_HOST="${FORCE_HOST:-}"
VERBOSE="${VERBOSE:-0}"
EMAIL_RE='^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'

# ---- transport: sets NET_IN / NET_OUT fds (plaintext /dev/tcp or STARTTLS) --
net_open() { # $1 host  $2 port
  if [[ "$SMTP_TLS" == "1" ]]; then
    command -v openssl >/dev/null 2>&1 || { echo "openssl required for SMTP_TLS=1" >&2; return 2; }
    coproc NETCO { openssl s_client -quiet -crlf -starttls smtp -connect "$1:$2" 2>/dev/null; }
    NET_IN=${NETCO[0]}; NET_OUT=${NETCO[1]}; NET_PID=$NETCO_PID
  else
    exec 9<>"/dev/tcp/$1/$2" 2>/dev/null || return 1
    NET_IN=9; NET_OUT=9; NET_PID=""
  fi
}
net_close() {
  printf 'QUIT\r\n' >&"${NET_OUT}" 2>/dev/null
  if [[ "$SMTP_TLS" == "1" ]]; then
    [[ -n "${NET_PID:-}" ]] && kill "$NET_PID" 2>/dev/null
  else
    exec 9<&- 9>&- 2>/dev/null
  fi
}
net_send() { printf '%s\r\n' "$1" >&"${NET_OUT}"; }
net_read() { # -> REPLY_TEXT, REPLY_CODE (last line's 3-digit code)
  REPLY_TEXT=""; REPLY_CODE=""
  local line
  while IFS= read -r -t "$TIMEOUT" -u "$NET_IN" line; do
    line=${line%$'\r'}
    REPLY_TEXT+="$line"$'\n'
    if [[ "$line" =~ ^([0-9]{3})([[:space:]]|$) ]]; then REPLY_CODE=${BASH_REMATCH[1]}; break; fi
  done
}

# ---- one full SMTP verification against a given host -----------------------
smtp_verify() { # $1 host  $2 port  $3 email
  local host=$1 port=$2 email=$3
  local domain=${email#*@} user=${email%@*}
  local ehlo vrfy_code expn_code mf_code rcpt_code ca_code transcript=""

  if ! net_open "$host" "$port"; then printf '%-40s CONN_ERROR (%s:%s)\n' "$email" "$host" "$port"; return; fi

  [[ "$SMTP_TLS" == "1" ]] || { net_read; transcript+="$REPLY_TEXT"; }       # banner
  net_send "EHLO $HELO_HOST";        net_read; ehlo=$REPLY_TEXT; transcript+="> EHLO\n$REPLY_TEXT"
  net_send "VRFY $email";            net_read; vrfy_code=$REPLY_CODE; transcript+="> VRFY\n$REPLY_TEXT"
  net_send "EXPN $user";             net_read; expn_code=$REPLY_CODE; transcript+="> EXPN\n$REPLY_TEXT"
  net_send "MAIL FROM:<$MAIL_FROM>"; net_read; mf_code=$REPLY_CODE;   transcript+="> MAIL FROM\n$REPLY_TEXT"
  net_send "RCPT TO:<$email>";       net_read; rcpt_code=$REPLY_CODE; transcript+="> RCPT TO\n$REPLY_TEXT"
  # catch-all probe: does the server accept a random non-existent mailbox too?
  net_send "RSET";                   net_read
  net_send "MAIL FROM:<$MAIL_FROM>"; net_read
  net_send "RCPT TO:<catchall-probe-$RANDOM$RANDOM@$domain>"; net_read; ca_code=$REPLY_CODE
  transcript+="> RCPT (catch-all probe)\n$REPLY_TEXT"
  net_close

  # ---- classify ----
  local verdict catchall="no"
  [[ "$ca_code" =~ ^25[0-1]$ ]] && catchall="yes"
  case "$rcpt_code" in
    250|251)  [[ "$catchall" == "yes" ]] && verdict="CATCH-ALL (unverifiable)" || verdict="DELIVERABLE" ;;
    252)      verdict="ACCEPT-CANNOT-VERIFY" ;;
    450|451|452|421) verdict="TEMP/GREYLISTED (retry)" ;;
    550|551|553|501|554) verdict="REJECTED (no mailbox)" ;;
    530)      verdict="STARTTLS-REQUIRED (re-run SMTP_TLS=1)" ;;
    "")       verdict="NO_RESPONSE/TIMEOUT" ;;
    *)        verdict="UNKNOWN($rcpt_code)" ;;
  esac
  # VRFY/EXPN summary (502 = disabled, common & normal)
  local vrfy="off" expn="off"
  case "$vrfy_code" in 250|251) vrfy="user-exists";; 252) vrfy="cannot-verify";; 550|551) vrfy="no-user";; 502|252) vrfy="disabled";; esac
  case "$expn_code" in 250|251) expn="ok";; 550) expn="no-list";; 502) expn="disabled";; esac

  printf '%-40s %-26s rcpt=%s vrfy=%s expn=%s catch-all=%s\n' \
         "$email" "$verdict" "${rcpt_code:-none}" "$vrfy" "$expn" "$catchall"
  [[ "$VERBOSE" == "1" ]] && printf '%b\n' "$transcript" | sed 's/^/    /'
}

# ---- MX lookup + syntax gate ----------------------------------------------
validate_email() {
  local email=$1 host domain
  email="${email//[$'\r\n\t ']/}"
  [[ -z "$email" ]] && return
  if ! [[ "$email" =~ $EMAIL_RE ]]; then printf '%-40s SYNTAX_INVALID\n' "$email"; return; fi
  domain=${email#*@}
  host="$FORCE_HOST"
  if [[ -z "$host" ]]; then
    host=$(dig +short mx "$domain" 2>/dev/null | sort -n | awk 'NR==1{print $2}')
    [[ -z "$host" ]] && host=$(dig +short a "$domain" 2>/dev/null | awk 'NR==1{print}')   # implicit MX
  fi
  [[ -z "$host" ]] && { printf '%-40s NO_MX\n' "$email"; return; }
  host=${host%.}
  smtp_verify "$host" "$SMTP_PORT" "$email"
  sleep "$DELAY"
}

SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"

main() {
  local list="${1:-}"
  if [[ ! -f "$list" ]]; then
    echo "Usage: $0 emails.txt   (one e-mail per line)"; exit 1
  fi
  export HELO_HOST MAIL_FROM TIMEOUT SMTP_PORT SMTP_TLS FORCE_HOST DELAY VERBOSE
  printf '%-40s %-26s %s\n' "EMAIL" "VERDICT" "DETAILS"
  # Re-invoke this script once per address (shell-agnostic; no exported funcs).
  if command -v parallel >/dev/null 2>&1; then
    grep -vE '^[[:space:]]*$' "$list" | parallel -j "$JOBS" bash "$SELF" --one {}
  else
    grep -vE '^[[:space:]]*$' "$list" | xargs -P "$JOBS" -I{} bash "$SELF" --one {}
  fi
}

# Dispatch: single-address worker, test sourcing, or normal run.
if [[ "${1:-}" == "--one" ]]; then
  validate_email "${2:-}"
elif [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  main "$@"
fi
