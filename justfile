# Checks for the plugin. Needs noctalia, luau-lsp, lune and stylua on PATH,
# and noctalia.d.luau in the repository root; `nix develop` provides all of it.

# Run every check, as CI does.
check: lint typecheck test format-check

# Noctalia's manifest check, which also matches the settings the code reads
# against the ones plugin.toml declares.
lint:
    noctalia plugins lint comin

# Type checking against the plugin API (.luaurc: nonstrict).
typecheck:
    @test -f noctalia.d.luau || { echo "noctalia.d.luau missing: run nix develop, or copy it from noctalia-dev/official-plugins" >&2; exit 1; }
    luau-lsp analyze --platform=standard --definitions=@noctalia=noctalia.d.luau comin/*.luau

# Unit tests for comin/common.luau.
test:
    lune run tests/common.test.luau

format-check:
    stylua --check comin tests

# Rewrite the Luau files in place.
fmt:
    stylua comin tests
