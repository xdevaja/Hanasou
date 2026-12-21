# Contributing to Hanasou!

## Local development

Use an Apple silicon Mac running macOS 14 or later with Swift 6.2 or later and the macOS 26 SDK or later. Quit Hanasou! before replacing a build. Run these commands from the repository root.

```sh
./build.command
open './Hanasou!.app'
```

The build signs the app locally and runs its self-test. Quit the app before running the following checks. The provider and setup checks use temporary Keychain entries. The installation check mounts a temporary disk image.

```sh
bash Tests/test-install.sh
bash Tests/test-ollama.sh
exe='./Hanasou!.app/Contents/MacOS/Hanasou'
"$exe" --check-provider
"$exe" --check-setup
"$exe" --check-history
"$exe" --check-workflow
"$exe" --check-overlay
"$exe" --check-review
"$exe" --check-collection
"$exe" --check-dataset
```

## Report a problem

Include macOS version, chip, app version, input method, language pair and the provider and model involved. Describe what you did, what you expected and what happened. Reproduce with an invented phrase and redact personal details from screenshots. If the repository offers private vulnerability reporting, use it for security concerns. Otherwise request a private contact channel without posting sensitive details.

## Prepare a change

1. Build on Apple silicon using the [local instructions](#local-development). Quit the app before replacing a build. Source builds share preferences and credentials with other builds using the same bundle identity.
2. Keep changes focused. Preserve keyboard focus, typed input, language pairs, personal presets and offline use. Discuss changes to data collection or provider requests before implementing them.
3. Use isolated preferences, temporary directories and simulated providers. The [check commands](#local-development) include History, workflow, overlay, provider, review, collection and dataset tests. Run relevant checks sequentially with the app closed. Use the mock Ollama test for API changes. Identify checks you could not run.
4. Update documentation and include the behavior change, test results and any limitations in your pull request. Review your diff and run `git diff --check`.

Never submit real conversations, recordings, exported examples, credentials, model weights or signing material. Keep test artifacts outside Git. Only include material you have permission to distribute and preserve upstream notices. The project does not accept training data through GitHub.
