# Flutter Repository Working Rules

These instructions apply to this repository and all of its subdirectories.

- Read `docs/project-context/handoff-summary.txt` and directly relevant release or deployment documentation before changing files.
- Explain the exact scope before each change and summarize exact changed files and proportional verification afterward.
- Preserve existing working behavior. Keep changes narrow and avoid unrelated redesign.
- Read-only inspection, comparisons, formatting checks, analysis, tests, and other non-destructive verification may proceed without approval.
- Harmless formatting fixes may be made within an already approved file scope.
- Ask for explicit owner approval before deleting or moving material files; rewriting Git history; changing or rotating credentials or cloud configuration; installing or upgrading dependencies or extensions; changing package ID, version, API endpoints, Firebase, Maps, authentication, tracking, or Dart application logic; creating a remote; pushing; publishing; or materially expanding the active scope.
- Never print or commit API keys, passwords, tokens, signing values, keystores, private configuration, or other credential contents.
- Before destructive work, resolve exact absolute targets and verify recoverable safety copies.
- If a safe verification step fails, diagnose it and fix only an in-scope harmless cause. Ask before any fix that changes scope or behavior.
- If scope or safety is uncertain, stop and report rather than guessing.
- Keep `android/maps.properties`, `android/key.properties`, and `android/app/google-services.json` local and ignored. Keep APKs, AABs, `build/`, and `artifacts/` out of normal source control.
- Do not delete the verified pre-history-rewrite bundle or mirror until the cleanup checkpoint in the handoff summary is fully satisfied and the owner explicitly approves final bundle deletion.
