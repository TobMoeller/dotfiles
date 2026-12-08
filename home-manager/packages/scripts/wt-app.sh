# shellcheck shell=bash
# wt app - the running app of a worktree, for browser tests. Sourced by `wt`
# (uses its die, env_value, has_compose_file, WT_ROOT); not run on its own.
#
#   wt app up [<worktree>] [--full|--workers] [--data <name>] [--fresh] [--wait] [--port N]
#       Brings the worktree's app up and prints its URL. Three modes:
#       (default) simple: the worktree's own database + redis, the frontend
#                 built once (vite build in the npm-run-dev container), Laravel
#                 via `php artisan serve` on 127.0.0.1:<port>. No traefik, no
#                 websocket, no Keycloak login. Any number of worktrees at once.
#       --full    compose profile `app` behind traefik: nginx, fpm, vite dev
#                 server and websockets at https://rtm-<n>.dev.local.redicals.de.
#                 Needs the service-router (traefik on 443) running. Keycloak
#                 login only once that redirect URI is registered in the realm.
#       --workers compose profile `full`: like --full plus queues, scheduler and
#                 the RabbitMQ listener. Exclusive: refused while another
#                 compose project (another worktree or the main checkout) runs
#                 a scheduler, because both would consume the same shared
#                 RabbitMQ queues and run scheduled jobs twice. --wait polls
#                 every 30 s for up to an hour instead of refusing.
#       Data: --data <name> wipes the app database, loads the snapshot <name>
#       and runs the migrations the branch adds on top. --fresh runs
#       migrate:fresh --seed. Without either: an empty database gets
#       migrate --seed, an existing one only migrate.
#   wt app down [<worktree>]
#       Stops what `up` started (database and redis keep running, `wt testdb`
#       uses them), restores the .env keys --full changed, removes the
#       worktree's .playwright-cli directory.
#   wt app status [<worktree>]
#   wt app snapshot <name> [<worktree>]
#       Dumps the worktree's app database as the named base state
#       (~/.local/share/wt/dumps/<name>.sql.gz plus a .meta file). Replaces an
#       older snapshot of that name.
#   wt app dumps
#       Lists the snapshots with date, branch and age.

APP_STATE_ROOT="${XDG_STATE_HOME:-$HOME/.local/state}/wt/app"
APP_DUMP_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/wt/dumps"
APP_MARIADB_IMAGE="mariadb:11.4"
APP_DOMAIN="dev.local.redicals.de"
APP_FULL_KEYS=(APP_URL RTM_HOST VITE_URL KEYCLOAK_REDIRECT_URI)

app_say() { echo "wt app: $*"; }
app_warn() { echo "wt app: WARNING: $*" >&2; }
app_die() { echo "wt app: $*" >&2; exit 1; }

# worktree path from an optional argument (default: the one we are in)
app_resolve_path() {
    local target=${1:-} path
    if [[ -z "$target" ]]; then
        path=$(git rev-parse --show-toplevel 2>/dev/null) || app_die "not inside a git worktree; pass <repo/branch-dir>"
    elif [[ -d "$target" ]]; then
        path=$(cd "$target" && pwd)
    else
        path="$WT_ROOT/$target"
        [[ -d "$path" ]] || app_die "no worktree $target under $WT_ROOT"
    fi
    [[ -f "$path/.env" ]] || app_die "$path has no .env"
    has_compose_file "$path" || app_die "$path has no docker compose file"
    printf '%s\n' "$path"
}

# number derived like tools/setup-worktree.sh: the last RTM key of the branch
# mod 10000, else a hash of the branch name
app_offset() {
    local path=$1 branch ticket
    branch=$(git -C "$path" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
    [[ "$branch" == "HEAD" || -z "$branch" ]] && branch=$(basename "$path")
    ticket=$(grep -oiE 'RTM-[0-9]+' <<< "$branch" | tail -n1 | grep -oE '[0-9]+' || true)
    if [[ -n "$ticket" ]]; then
        echo $(( 10#$ticket % 10000 ))
    else
        echo $(( $(cksum <<< "$branch" | cut -d' ' -f1) % 10000 ))
    fi
}

# 61000-65499: above the ephemeral range, apart from the DB (1xxxx) and redis
# (2xxxx) bands of setup-worktree.sh
app_default_port() { echo $(( 61000 + $1 % 4500 )); }

app_listening() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }

app_compose() {
    local path=$1; shift
    ( cd "$path" && WEBSOCKET_HOST_PORT=0 PROMETHEUS_HOST_PORT=0 docker compose "$@" )
}

# --- database ----------------------------------------------------------------

app_db_vars() {
    local env=$1/.env
    APP_DB_PORT=$(env_value "$env" DB_PORT)
    APP_DB_NAME=$(env_value "$env" DB_DATABASE)
    APP_DB_USER=$(env_value "$env" DB_USERNAME)
    APP_DB_PASS=$(env_value "$env" DB_PASSWORD)
    [[ -n "$APP_DB_PORT" && -n "$APP_DB_NAME" ]] || app_die "DB_PORT or DB_DATABASE missing in $env"
}

# php one-liner against the app database on the host port; prints its output
app_db_php() {
    local path=$1 code=$2
    ( cd "$path" && php -r '$pdo = new PDO("mysql:host=127.0.0.1;port=" . $argv[1] . ";dbname=" . $argv[2], $argv[3], $argv[4]); '"$code" \
        "$APP_DB_PORT" "$APP_DB_NAME" "$APP_DB_USER" "$APP_DB_PASS" )
}

app_db_up() {
    local path=$1
    app_db_vars "$path"
    app_compose "$path" up -d database redis >/dev/null || app_die "docker compose up -d database redis failed"
    local waited=0
    until app_db_php "$path" 'exit(0);' 2>/dev/null; do
        (( waited < 120 )) || app_die "MariaDB on 127.0.0.1:$APP_DB_PORT not reachable after 120 s"
        sleep 3; waited=$(( waited + 3 ))
    done
}

app_has_migrations() {
    app_db_php "$1" 'exit($pdo->query("SHOW TABLES LIKE \"migrations\"")->fetch() ? 0 : 1);' 2>/dev/null
}

app_pending_migrations() {
    ( cd "$1" && php artisan migrate:status --pending 2>/dev/null ) | grep -c 'Pending' || true
}

app_mariadb() {
    docker run --rm -i --network host -e MYSQL_PWD="$APP_DB_PASS" "$APP_MARIADB_IMAGE" "$@" \
        -h127.0.0.1 -P"$APP_DB_PORT" -u"$APP_DB_USER"
}

app_data() {
    local path=$1 data=$2 fresh=$3
    if [[ -n "$data" ]]; then
        local dump="$APP_DUMP_DIR/$data.sql.gz" meta="$APP_DUMP_DIR/$data.meta"
        [[ -f "$dump" ]] || app_die "no snapshot '$data' ($dump) — wt app dumps"
        app_say "loading snapshot '$data' into $APP_DB_NAME (wipes the app database) ..."
        ( cd "$path" && php artisan db:wipe --force >/dev/null ) || app_die "db:wipe failed"
        gunzip -c "$dump" | app_mariadb mariadb "$APP_DB_NAME" || app_die "loading $dump failed"
        local pending
        pending=$(app_pending_migrations "$path")
        ( cd "$path" && php artisan migrate --force ) || app_die "migrate after the snapshot failed"
        app_say "snapshot loaded, $pending migration(s) of this branch applied on top"
        local made age_days
        made=$(sed -n 's/^date=//p' "$meta" 2>/dev/null || true)
        if [[ -n "$made" ]]; then
            age_days=$(( ( $(date +%s) - $(date -d "$made" +%s) ) / 86400 ))
            if (( age_days > 28 )); then
                app_warn "snapshot '$data' is $age_days days old — refresh it: wt app up --data $data, add what is missing, wt app snapshot $data"
            fi
        fi
        if (( pending > 5 )); then
            app_warn "$pending migrations were missing in snapshot '$data' — time for a new snapshot"
        fi
    elif (( fresh )); then
        ( cd "$path" && php artisan migrate:fresh --seed --force ) || app_die "migrate:fresh --seed failed"
    elif app_has_migrations "$path"; then
        ( cd "$path" && php artisan migrate --force ) || app_die "migrate failed"
    else
        ( cd "$path" && php artisan migrate --seed --force ) || app_die "migrate --seed failed"
    fi
}

# --- frontend ----------------------------------------------------------------

# node_modules older than the lockfile (the reflink copy from the main
# checkout, or a branch that changed dependencies): install on the host, keep
# the lockfile as git has it. All modes; the vite dev server of --full uses
# the same node_modules.
app_node_modules() {
    local path=$1
    if [[ ! -f "$path/node_modules/.package-lock.json" || "$path/package-lock.json" -nt "$path/node_modules/.package-lock.json" ]]; then
        if git -C "$path" diff --quiet -- package-lock.json; then
            app_say "node_modules older than package-lock.json — npm install ..."
            ( cd "$path" && npm install --no-audit --no-fund ) || app_die "npm install failed"
            git -C "$path" diff --quiet -- package-lock.json || git -C "$path" checkout -- package-lock.json
            touch "$path/node_modules/.package-lock.json"
        else
            app_warn "package-lock.json has uncommitted changes, npm install skipped"
        fi
    fi
}

# simple mode: a production build in public/build, rebuilt when sources are
# newer than its manifest
app_build() {
    local path=$1
    # a hot file from a vite dev server that is gone would point every asset at it
    if [[ -f "$path/public/hot" ]]; then
        app_say "removing stale public/hot (no vite dev server in simple mode)"
        rm -f "$path/public/hot"
    fi

    local manifest=""
    for manifest in "$path/public/build/manifest.json" "$path/public/build/.vite/manifest.json"; do
        [[ -f "$manifest" ]] && break
        manifest=""
    done
    local stale=""
    if [[ -z "$manifest" ]]; then
        stale="no build yet"
    else
        local changed
        changed=$(cd "$path" && find resources package.json package-lock.json vite.config.* -newer "$manifest" -type f -print -quit 2>/dev/null || true)
        [[ -n "$changed" ]] && stale="$changed changed"
    fi
    if [[ -n "$stale" ]]; then
        app_say "building the frontend ($stale) ..."
        app_compose "$path" run --rm --no-deps npm-run-dev run build || app_die "frontend build failed"
    fi
}

# --- workers lock --------------------------------------------------------------

# compose projects other than $1 with a running scheduler container
# Schedulers of other compose projects of the same repository (main checkout
# or any of its worktrees). Another repository's scheduler shares no queue
# with this one and does not count; a project whose directory is gone cannot
# be placed and counts, to be safe.
app_other_schedulers() {
    local own=$1 path=$2 repo project dir other
    repo=$(git -C "$path" rev-parse --path-format=absolute --git-common-dir)
    docker ps --filter label=com.docker.compose.service=scheduler \
        --format '{{.Label "com.docker.compose.project"}}	{{.Label "com.docker.compose.project.working_dir"}}' \
        | sort -u | while IFS=$'\t' read -r project dir; do
            [[ "$project" == "$own" ]] && continue
            other=$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)
            [[ -z "$other" || "$other" == "$repo" ]] && echo "$project"
        done
    return 0
}

# --- .env keys of --full ------------------------------------------------------

app_set_env() {
    local file=$1 key=$2 value=$3
    if grep -qE "^${key}=" "$file"; then
        sed -i -E "s|^${key}=.*|${key}=${value}|" "$file"
    else
        [[ -s "$file" && -n "$(tail -c 1 "$file")" ]] && printf '\n' >> "$file"
        printf '%s=%s\n' "$key" "$value" >> "$file"
    fi
}

app_env_backup() {
    local path=$1 state=$2 key
    [[ -f "$state/env-backup" ]] && return 0
    : > "$state/env-backup"
    for key in "${APP_FULL_KEYS[@]}"; do
        if grep -qE "^${key}=" "$path/.env"; then
            grep -E "^${key}=" "$path/.env" | head -1 >> "$state/env-backup"
        else
            echo "#unset ${key}" >> "$state/env-backup"
        fi
    done
}

app_env_restore() {
    local path=$1 state=$2 line key
    [[ -f "$state/env-backup" ]] || return 0
    while IFS= read -r line; do
        if [[ "$line" == "#unset "* ]]; then
            key=${line#"#unset "}
            sed -i -E "/^${key}=/d" "$path/.env"
        else
            key=${line%%=*}
            app_set_env "$path/.env" "$key" "${line#*=}"
        fi
    done < "$state/env-backup"
    rm -f "$state/env-backup"
}

# --- commands ------------------------------------------------------------------

app_state_dir() {
    local project
    project=$(env_value "$1/.env" COMPOSE_PROJECT_NAME)
    [[ -n "$project" ]] || app_die "no COMPOSE_PROJECT_NAME in $1/.env"
    printf '%s\n' "$APP_STATE_ROOT/$project"
}

app_running() {
    local state=$1 mode
    mode=$(cat "$state/mode" 2>/dev/null || true)
    case "$mode" in
        simple) [[ -f "$state/pid" ]] && kill -0 "$(cat "$state/pid")" 2>/dev/null ;;
        full|workers) [[ -n "$(cat "$state/project" 2>/dev/null)" ]] \
            && docker ps -q --filter "label=com.docker.compose.project=$(cat "$state/project")" \
                --filter label=com.docker.compose.service=web | grep -q . ;;
        *) return 1 ;;
    esac
}

app_up() {
    local mode=simple data="" fresh=0 wait=0 port="" target=""
    while (( $# )); do
        case "$1" in
            --full) mode=full ;;
            --workers) mode=workers ;;
            --data) data=${2:?--data needs a snapshot name}; shift ;;
            --fresh) fresh=1 ;;
            --wait) wait=1 ;;
            --port) port=${2:?--port needs a number}; shift ;;
            -*) app_die "up: unknown option $1" ;;
            *) target=$1 ;;
        esac
        shift
    done
    [[ -n "$data" && $fresh -eq 1 ]] && app_die "up: --data and --fresh exclude each other"

    local path state project offset
    path=$(app_resolve_path "$target")
    state=$(app_state_dir "$path")
    project=$(env_value "$path/.env" COMPOSE_PROJECT_NAME)
    offset=$(app_offset "$path")
    mkdir -p "$state"

    if app_running "$state"; then
        local running
        running=$(cat "$state/mode")
        if [[ "$running" != "$mode" ]]; then
            app_die "already up in mode $running — wt app down first"
        fi
        if [[ -z "$data" && $fresh -eq 0 ]]; then
            app_say "already up: $(cat "$state/url")"
            return 0
        fi
    fi

    if [[ "$mode" == "workers" ]]; then
        local others waited=0
        while others=$(app_other_schedulers "$project" "$path"); [[ -n "$others" ]]; do
            if (( ! wait )); then
                app_die "workers already run in: $(tr '\n' ' ' <<< "$others")— only one stack with queues and scheduler at a time (--wait to queue up)"
            fi
            (( waited < 3600 )) || app_die "still busy after an hour: $others"
            app_say "workers busy in $(tr '\n' ' ' <<< "$others")— waiting ..."
            sleep 30; waited=$(( waited + 30 ))
        done
    fi
    if [[ "$mode" != "simple" ]]; then
        docker ps -q --filter publish=443 | grep -q . \
            || app_die "nothing listens on 443 — start the service-router (traefik) first, or use the simple mode"
    fi

    app_say "$path · mode $mode"
    app_db_up "$path"
    app_data "$path" "$data" "$fresh"
    app_node_modules "$path"

    local url
    if [[ "$mode" == "simple" ]]; then
        app_running "$state" || {
            port=${port:-$(app_default_port "$offset")}
            if app_listening "$port"; then app_die "port $port is taken — pass --port N"; fi
            app_build "$path"
            # setsid: serve and its php -S child get their own process group,
            # which `down` kills as a whole
            (
                cd "$path" || exit 1
                setsid env APP_URL="http://127.0.0.1:$port" SESSION_DOMAIN=null SESSION_SECURE_COOKIE=false MAIL_MAILER=log \
                    php artisan serve --host=127.0.0.1 --port="$port" > "$state/serve.log" 2>&1 < /dev/null &
                echo $! > "$state/pid"
            )
            url="http://127.0.0.1:$port"
            echo simple > "$state/mode"
            echo "$url" > "$state/url"
        }
        url=$(cat "$state/url")
    elif ! app_running "$state"; then
        local host="rtm-$offset.$APP_DOMAIN" vite="vite-$offset.$APP_DOMAIN" profile=app
        [[ "$mode" == "workers" ]] && profile=full
        app_env_backup "$path" "$state"
        app_set_env "$path/.env" APP_URL "https://$host"
        app_set_env "$path/.env" RTM_HOST "$host"
        app_set_env "$path/.env" VITE_URL "$vite"
        app_set_env "$path/.env" KEYCLOAK_REDIRECT_URI "https://$host/oauth/callback"
        echo "$mode" > "$state/mode"
        echo "$project" > "$state/project"
        url="https://$host"
        echo "$url" > "$state/url"
        app_say "starting compose profile $profile (first run builds the images) ..."
        app_compose "$path" --profile "$profile" up -d || app_die "docker compose --profile $profile up -d failed (wt app down cleans up)"
    else
        url=$(cat "$state/url")
    fi

    # ready when the login page answers
    local waited=0 limit=60 code
    [[ "$mode" != "simple" ]] && limit=600
    until code=$(curl -sk -o /dev/null -w '%{http_code}' "$url/login"); [[ "$code" == "200" ]]; do
        if (( waited >= limit )); then
            [[ "$mode" == "simple" ]] && tail -20 "$state/serve.log" >&2
            app_die "$url/login answers $code after $limit s (wt app status, wt app down)"
        fi
        sleep 2; waited=$(( waited + 2 ))
    done

    app_say "up: $url (mode $mode)"
    case "$mode" in
        simple) app_say "no websocket and no Keycloak login here; log in with a password or a link the test creates" ;;
        *) app_say "Keycloak login only if https://rtm-$offset.$APP_DOMAIN/oauth/callback is registered in the realm" ;;
    esac
}

app_down() {
    local target=${1:-} path state mode
    path=$(app_resolve_path "$target")
    state=$(app_state_dir "$path")
    mode=$(cat "$state/mode" 2>/dev/null || true)

    case "$mode" in
        simple)
            if [[ -f "$state/pid" ]]; then
                kill -- "-$(cat "$state/pid")" 2>/dev/null || kill "$(cat "$state/pid")" 2>/dev/null || true
            fi
            ;;
        full|workers)
            local profile=app services
            [[ "$mode" == "workers" ]] && profile=full
            services=$(app_compose "$path" --profile "$profile" config --services | grep -vx -e database -e redis | tr '\n' ' ')
            # shellcheck disable=SC2086 # one word per service
            app_compose "$path" --profile "$profile" rm -sf $services >/dev/null || true
            app_env_restore "$path" "$state"
            rm -f "$path/public/hot"
            ;;
        "") app_say "nothing running for $path" ;;
    esac
    rm -rf "$path/.playwright-cli"
    rm -f "$state/mode" "$state/pid" "$state/url" "$state/project"
    [[ -n "$mode" ]] && app_say "down ($mode); database and redis keep running"
    return 0
}

app_status() {
    local target=${1:-} path state
    path=$(app_resolve_path "$target")
    state=$(app_state_dir "$path")
    if app_running "$state"; then
        app_say "up: $(cat "$state/url") (mode $(cat "$state/mode"))"
    elif [[ -f "$state/mode" ]]; then
        app_say "mode $(cat "$state/mode") recorded but not answering — wt app down, then up again"
    else
        app_say "not running"
    fi
    local others
    others=$(app_other_schedulers "$(env_value "$path/.env" COMPOSE_PROJECT_NAME)" "$path")
    [[ -n "$others" ]] && app_say "workers run in: $(tr '\n' ' ' <<< "$others")"
    return 0
}

app_snapshot() {
    local name=${1:?wt app snapshot needs a name} target=${2:-} path
    [[ "$name" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || app_die "snapshot: name must be [a-z0-9_-]"
    path=$(app_resolve_path "$target")
    app_db_vars "$path"
    app_db_php "$path" 'exit(0);' 2>/dev/null || app_die "snapshot: database not reachable — wt app up first"
    mkdir -p "$APP_DUMP_DIR"
    local tmp="$APP_DUMP_DIR/.$name.sql.gz.tmp"
    app_mariadb mariadb-dump --single-transaction --no-tablespaces --routines --skip-comments "$APP_DB_NAME" \
        | gzip > "$tmp" || { rm -f "$tmp"; app_die "snapshot: dump failed"; }
    mv "$tmp" "$APP_DUMP_DIR/$name.sql.gz"
    {
        echo "date=$(date -Iseconds)"
        echo "branch=$(git -C "$path" rev-parse --abbrev-ref HEAD)"
        echo "head=$(git -C "$path" rev-parse --short HEAD)"
    } > "$APP_DUMP_DIR/$name.meta"
    app_say "snapshot '$name' written ($(du -h "$APP_DUMP_DIR/$name.sql.gz" | cut -f1)): $APP_DUMP_DIR/$name.sql.gz"
}

app_dumps() {
    [[ -d "$APP_DUMP_DIR" ]] || { app_say "no snapshots yet ($APP_DUMP_DIR)"; return 0; }
    local f name
    for f in "$APP_DUMP_DIR"/*.sql.gz; do
        [[ -e "$f" ]] || { app_say "no snapshots yet"; return 0; }
        name=$(basename "$f" .sql.gz)
        printf '%-20s %s  %s  %s\n' "$name" \
            "$(sed -n 's/^date=//p' "$APP_DUMP_DIR/$name.meta" 2>/dev/null)" \
            "$(sed -n 's/^branch=//p' "$APP_DUMP_DIR/$name.meta" 2>/dev/null)" \
            "$(du -h "$f" | cut -f1)"
    done
}

cmd_app() {
    local sub=${1:-}
    shift || true
    case "$sub" in
        up) app_up "$@" ;;
        down) app_down "$@" ;;
        status) app_status "$@" ;;
        snapshot) app_snapshot "$@" ;;
        dumps) app_dumps ;;
        *) app_die "up | down | status | snapshot <name> | dumps" ;;
    esac
}
