# Sourced by the other scripts. Works out which Apple team and app ID to build with.
export CAPTEN_VERSION; CAPTEN_VERSION=$(cat "$(dirname "${BASH_SOURCE[0]}")/../VERSION")
if [ -z "${CAPTEN_TEAM:-}" ]; then
  CAPTEN_TEAM=$(security find-certificate -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject -nameopt multiline 2>/dev/null \
    | awk -F' = ' '/organizationalUnitName/ {print $2; exit}' || true)
fi
export CAPTEN_TEAM="${CAPTEN_TEAM:-}"
# App IDs are unique across all of Apple, so anyone else needs their own.
if [ -z "${CAPTEN_ID:-}" ]; then
  if [ "$CAPTEN_TEAM" = D3TJHQZD9N ]; then CAPTEN_ID=com.ericclemmons.capten
  else CAPTEN_ID="com.$(whoami | tr -cd 'a-zA-Z0-9').capten"; fi
fi
export CAPTEN_ID
