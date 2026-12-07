{ config, lib, pkgs, ... }:

# Global npm packages that have to be there: installed on switch only when
# missing, never pinned. Updates go through `npm update -g` as usual.
let
  prefix = "${config.home.homeDirectory}/.npm-global";
  packages = [ "@anthropic-ai/claude-code" "@playwright/cli" ];
in {
  home.activation.npmGlobals = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    for pkg in ${lib.escapeShellArgs packages}; do
      if [[ ! -d "${prefix}/lib/node_modules/$pkg" ]]; then
        PATH="${pkgs.nodejs_26}/bin:$PATH" run npm install --global --prefix "${prefix}" "$pkg" \
          || warnEcho "$pkg not installed (npm install failed)"
      fi
    done
  '';

  claudeExternalSkills."playwright-cli" = "${prefix}/lib/node_modules/@playwright/cli/skills/playwright-cli";
}
