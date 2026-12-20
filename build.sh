#!/bin/sh
# Build the noarch RPM.
#   ./build.sh          -> uses the Sailfish Platform SDK (Docker image coderus/sailfishos-platform-sdk)
#   ./build.sh local    -> uses rpmbuild from Homebrew (brew install rpm)
set -e
cd "$(dirname "$0")"
NAME=headphonefixer
VER=$(sed -n 's/^Version:[[:space:]]*//p' rpm/$NAME.spec)
rm -rf build && mkdir -p build/SOURCES build/SPECS
tar --exclude=build --exclude=.git -czf build/SOURCES/$NAME-$VER.tar.gz --transform "s,^\./,$NAME-$VER/," -C . . 2>/dev/null \
  || tar --exclude=build --exclude=.git -czf build/SOURCES/$NAME-$VER.tar.gz -s ",^\./,$NAME-$VER/," -C . .
cp rpm/$NAME.spec build/SPECS/
if [ "$1" = "local" ]; then
  rpmbuild -bb --define "_topdir $PWD/build" --define "_prefix /usr" --define "_datadir /usr/share" --define "_userunitdir /usr/lib/systemd/user" build/SPECS/$NAME.spec 2>&1 | grep -v "Recognition of file"
else
  docker run --rm -v "$PWD/build:/home/nemo/build" coderus/sailfishos-platform-sdk:latest \
    rpmbuild -bb --define "_topdir /home/nemo/build" /home/nemo/build/SPECS/$NAME.spec
fi
find build/RPMS -name '*.rpm'
