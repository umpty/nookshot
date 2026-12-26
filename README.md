<img src=".github/logo.svg" width="72" height="72" alt="">

# nookshot

Takes screenshots and screen recordings on macOS from the menu bar, marks them up at once and keeps everything on the Mac.

Not released yet.

## Install and update

```sh
curl -fsSL https://raw.githubusercontent.com/umpty/install/main/install.sh | sh -s -- nookshot
```

Run the same command again to update. With Homebrew: `brew install umpty/tap/nookshot` and `brew upgrade`.

## Usage

```sh
nookshot
nookshot umpty
```

```swift
import Nookshot

print(greet("umpty"))
```

## Development

```sh
make check
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
