setup-signing:
    ./scripts/setup-signing.sh

build:
    ./scripts/build.sh

install:
    ./scripts/install.sh

install-no-launch:
    ./scripts/install.sh --no-launch

test:
    swift test
