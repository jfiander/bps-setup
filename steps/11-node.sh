# Node.js (NodeSource) + Yarn (corepack). Frontend will move to React.
if ! command -v node >/dev/null || [[ "$(node -v)" != v${NODE_MAJOR}.* ]]; then
  curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" | bash -
  apt-get install -y nodejs
fi
# Node 25 and later no longer bundle corepack, which provides yarn. Install it from npm when missing.
command -v corepack >/dev/null || npm install -g corepack
corepack enable
corepack prepare yarn@stable --activate
