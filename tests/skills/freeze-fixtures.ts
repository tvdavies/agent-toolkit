// Shared production dependencies for the two offline kubectl harnesses.
export const github = `#!/usr/bin/env bash
case "$FAKE_HOLD" in
  missing) echo '[]' ;;
  error) exit 1 ;;
  *) echo '[{"name":"logging-service.production.hold"}]' ;;
esac
`;

export const monitoring = `  *" get application production-monitoring "*)
    echo '{"metadata":{"ownerReferences":[{"kind":"ApplicationSet","name":"platform-production"}]}}' ;;
  *" get application bare-metal-loki-helm "*)
    if [ -f "$HOME/loki" ]; then cat "$HOME/loki"
    elif [ -n "$FAKE_LOKI" ]; then echo "$FAKE_LOKI"
    else echo '{"metadata":{"resourceVersion":"42"},"spec":{"syncPolicy":{"automated":{"prune":true}}}}'; fi ;;
  *" patch application bare-metal-loki-helm "*)
    [ "$FAIL_PATCH" = yes ] && exit 1
    for arg; do :; done
    echo "$arg" > "$HOME/loki" ;;
`;
