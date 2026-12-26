setup-signing:
    ./scripts/setup-signing.sh

build:
    ./scripts/build.sh

# A copy that can run beside the installed steno without touching anything of the user's.
test-app:
    STENO_CODESIGN_IDENTITY=- ./scripts/build.sh .build/test/steno.app com.amxv.steno.test

# Runs two test copies at once and checks that they leave each other and the user's files alone.
test-copies: test-app
    python3 -I Tests/Copies/two_copies.py
    python3 -I Tests/Copies/move_home.py
    python3 -I Tests/Copies/update_open.py

release: build
    ./scripts/package-release.sh

install:
    ./scripts/install.sh

install-no-launch:
    ./scripts/install.sh --no-launch

test:
    swift test
