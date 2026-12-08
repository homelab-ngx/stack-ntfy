{
  config,
  lib,
  pkgs,
  ...
}:

# ntfy from nixpkgs' module, serving HTTP push notifications and its web app
# on port 2586 with SQLite storage.
#
# Runs as a static system user so /var/lib/ntfy-sh is a plain directory owned
# by ntfy-sh:ntfy-sh for clean backup paths and disk measurement.
#
# State layout in /var/lib/ntfy-sh:
#   user.db               users, password hashes, access rules and tokens
#   cache-file.db         cached messages (expires after 12 hours by default)
#   attachments/          cached attachments (expires after 3 hours by default)
#   first-admin-password  initial admin password when ADMIN_PASSWORD is unset

let
  port = 2586;
  stateDir = "/var/lib/ntfy-sh";
  dumpDir = "/var/backup/ntfy-sh";
  authFile = "${stateDir}/user.db";
  cacheFile = "${stateDir}/cache-file.db";
  attachmentDir = "${stateDir}/attachments";
  firstAdminPasswordFile = "${stateDir}/first-admin-password";
  runtimeDir = "/run/ntfy-sh";
  runtimeConfig = "${runtimeDir}/server.yml";
  adminPasswordStage = "${runtimeDir}/admin-password";

  # Runs as root ("+") before ensureAdmin: writes /run/ntfy-sh/server.yml from
  # stack variables, stages ADMIN_PASSWORD if set, and normalizes ownership of
  # SQLite files in case an operator restored a backup or ran ntfy as root.
  stageConfig = pkgs.writeShellScript "ntfy-stage-config" ''
    set -eu
    umask 077

    value() {
      if [ -s "/run/secrets/$1" ]; then
        cat "/run/secrets/$1"
      fi
    }

    install -d -m 0750 -o ntfy-sh -g ntfy-sh ${runtimeDir}
    install -d -m 0750 -o ntfy-sh -g ntfy-sh ${stateDir}
    install -d -m 0750 -o ntfy-sh -g ntfy-sh ${attachmentDir}

    for f in ${authFile} ${authFile}-wal ${authFile}-shm ${cacheFile} ${cacheFile}-wal ${cacheFile}-shm; do
      if [ -e "$f" ]; then
        chown ntfy-sh:ntfy-sh "$f"
      fi
    done

    domain=$(value HOMELAB_DOMAIN)
    base_url=$(value BASE_URL)
    if [ -n "$base_url" ]; then
      base_url=''${base_url%/}
    elif [ -n "$domain" ]; then
      base_url="https://ntfy.$domain"
    else
      base_url="http://localhost:${toString port}"
    fi

    auth_default=$(value AUTH_DEFAULT_ACCESS)
    if [ -z "$auth_default" ]; then
      auth_default="deny-all"
    fi

    require_login=false
    if [ "$auth_default" = "deny-all" ]; then
      require_login=true
    fi

    upstream_url=$(value UPSTREAM_BASE_URL)
    upstream_url=''${upstream_url%/}
    upstream_token=$(value UPSTREAM_ACCESS_TOKEN)

    ${pkgs.jq}/bin/jq -n \
      --arg base_url "$base_url" \
      --arg listen_http "0.0.0.0:${toString port}" \
      --arg auth_file "${authFile}" \
      --arg auth_default "$auth_default" \
      --argjson require_login "$require_login" \
      --arg cache_file "${cacheFile}" \
      --arg attachment_dir "${attachmentDir}" \
      --arg upstream_url "$upstream_url" \
      --arg upstream_token "$upstream_token" \
      '{
        "base-url": $base_url,
        "listen-http": $listen_http,
        "auth-file": $auth_file,
        "auth-default-access": $auth_default,
        "enable-login": true,
        "require-login": $require_login,
        "enable-signup": false,
        "behind-proxy": true,
        "proxy-forwarded-header": "X-Forwarded-For",
        "cache-file": $cache_file,
        "attachment-cache-dir": $attachment_dir
      }
      + (if $upstream_url != "" then { "upstream-base-url": $upstream_url } else {} end)
      + (if $upstream_url != "" and $upstream_token != "" then { "upstream-access-token": $upstream_token } else {} end)
      ' | ${pkgs.yq-go}/bin/yq -P '.' > ${runtimeConfig}.new

    chown ntfy-sh:ntfy-sh ${runtimeConfig}.new
    chmod 0600 ${runtimeConfig}.new
    mv ${runtimeConfig}.new ${runtimeConfig}

    rm -f ${adminPasswordStage}
    if [ -s /run/secrets/ADMIN_PASSWORD ]; then
      install -m 0400 -o ntfy-sh -g ntfy-sh /run/secrets/ADMIN_PASSWORD ${adminPasswordStage}
    fi
  '';

  # Runs as ntfy-sh right after stageConfig: applies ADMIN_PASSWORD when set,
  # or creates an initial admin account with a random password on first start
  # when no admin user exists yet.
  ensureAdmin = pkgs.writeShellScript "ntfy-ensure-admin" ''
    set -eu
    umask 077
    trap 'rm -f ${adminPasswordStage}' EXIT

    # ntfy CLI refuses to open a missing auth-file; creating an empty file lets
    # ntfy initialize the SQLite schema before the server starts.
    if [ ! -e ${authFile} ]; then
      install -m 0600 /dev/null ${authFile}
    fi

    ntfy_cmd() {
      NTFY_CONFIG_FILE=${runtimeConfig} ${config.services.ntfy-sh.package}/bin/ntfy "$@"
    }

    if [ -s ${adminPasswordStage} ]; then
      admin_pass=$(cat ${adminPasswordStage})
      if ntfy_cmd user list | ${pkgs.gnugrep}/bin/grep -q '^user admin ('; then
        NTFY_PASSWORD="$admin_pass" ntfy_cmd user change-pass admin >/dev/null
      else
        NTFY_PASSWORD="$admin_pass" ntfy_cmd user add --role=admin admin >/dev/null
      fi
      rm -f ${firstAdminPasswordFile}
    elif ! ntfy_cmd user list | ${pkgs.gnugrep}/bin/grep -q '(role: admin,'; then
      admin_pass=$(${pkgs.openssl}/bin/openssl rand -base64 18 | ${pkgs.coreutils}/bin/tr -d '\n')
      NTFY_PASSWORD="$admin_pass" ntfy_cmd user add --role=admin admin >/dev/null
      printf '%s\n' "$admin_pass" > ${firstAdminPasswordFile}.tmp
      chmod 0600 ${firstAdminPasswordFile}.tmp
      mv ${firstAdminPasswordFile}.tmp ${firstAdminPasswordFile}
    fi
  '';

  # Online copy of the user database with SQLite's backup API, so a backup
  # never reads user.db mid-write.
  dumpDb = pkgs.writeShellScript "ntfy-dump" ''
    set -eu
    umask 077
    install -d -m 0700 ${dumpDir}
    if [ ! -f "${authFile}" ]; then
      echo "no database yet"
      exit 0
    fi
    rm -f ${dumpDir}/user.db.new
    ${pkgs.sqlite}/bin/sqlite3 "${authFile}" ".backup '${dumpDir}/user.db.new'"
    mv ${dumpDir}/user.db.new ${dumpDir}/user.db
  '';
in
{
  users.users.ntfy-sh = {
    isSystemUser = true;
    group = "ntfy-sh";
    home = stateDir;
  };
  users.groups.ntfy-sh = { };

  services.ntfy-sh = {
    enable = true;
    settings = {
      base-url = "http://localhost:${toString port}";
      listen-http = "0.0.0.0:${toString port}";
      auth-file = authFile;
      auth-default-access = "deny-all";
      enable-login = true;
      require-login = true;
      enable-signup = false;
      behind-proxy = true;
      cache-file = cacheFile;
      attachment-cache-dir = attachmentDir;
    };
  };

  # Point the default CLI config path at the runtime server.yml so `ntfy user`,
  # `ntfy access` and `ntfy token` pick up the active auth-file and base-url.
  environment.etc."ntfy/server.yml".source = lib.mkForce runtimeConfig;

  environment.systemPackages = [
    pkgs.sqlite
  ];

  systemd.services.ntfy-sh = {
    serviceConfig = {
      DynamicUser = lib.mkForce false;
      User = "ntfy-sh";
      Group = "ntfy-sh";
      StateDirectoryMode = "0750";
      RuntimeDirectoryMode = "0750";
      ExecStartPre = [
        "+${stageConfig}"
        ensureAdmin
      ];
      ExecStart = lib.mkForce "${config.services.ntfy-sh.package}/bin/ntfy serve -c ${runtimeConfig}";
    };
  };

  systemd.services.ntfy-dump = {
    description = "Copy ntfy's user database for a backup";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = dumpDb;
    };
  };
}
