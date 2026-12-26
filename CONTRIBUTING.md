# Contributing

This project follows the [umpty handbook](https://github.com/umpty/handbook). Read `process.md` there before the first change.

```sh
make check
```

runs the lint, tests and audit of CI. `make fmt` formats. A change is ready when `make check` passes.

`make bundle` puts the application and a disk image into `dist`.

## Requirements

- macOS with Xcode, for the version of Swift in `.swift-version` or newer
- make, curl, git, jq and openssl
- `make setup` installs the remaining tools

## Views

The tests draw every view without a screen. To look at them:

```sh
mkdir -p /tmp/views && NOOKSHOT_PICTURES=/tmp/views swift test
```

## Live tests

`live/run.sh` installs the disk image, gives it its permission, and uses it with real keys and a real mouse. It changes permissions and takes over the screen, so it only runs on a worker of GitHub, in `live.yml`. Its pictures are an artifact of the run.

## Deviations

- Coverage is 80 percent. What talks to the real screen, keyboard and login item is a thin shell that `make check` cannot run. The live tests cover it.
- There is no Xcode project and no App Sandbox. The reasons are in [docs/brief.md](docs/brief.md#deviations).
- `.github/platforms` has macOS only, because everything here builds on its frameworks.
