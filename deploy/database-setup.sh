#!/bin/sh
# The database container runs this once, when it creates the database.
# The Null9 server gets an ordinary role that owns only its own database. The
# "peer" rule means that only the database container's own user can be "postgres".
psql -v ON_ERROR_STOP=1 -U postgres -c "CREATE ROLE null9 LOGIN" -c "CREATE DATABASE null9 OWNER null9"
cat > "$PGDATA/pg_hba.conf" <<'EOF'
local all postgres peer
local all null9 trust
EOF
