# Functions of the build scripts that download sources to DOWNLOADS, unless they
# are there, and check them against a sum.

LINUX_VERSION=6.18.70
LINUX_SHA256=92226180b2aebb92a50e71842f84d94d032ac5bbca38adbb9fd975ddeba4c31c

# Downloads a file and checks it. A file has its name only once it is complete.
fetch() {
    file=$DOWNLOADS/${1##*/}
    [ -f "$file" ] && return
    curl -fL -o "$file.partial" "$1"
    echo "$2  $file.partial" | sha256sum -c --quiet
    mv "$file.partial" "$file"
}

# Downloads the archive of a URL with a sum, and unpacks it to the directory of
# its name. The other arguments are those of tar that select files.
fetch_source() {
    fetch "$1" "$2"
    archive=${1##*/}
    source=$DOWNLOADS/${archive%.tar.*}
    shift 2
    [ -d "$source" ] && return
    mkdir -p "$source.partial"
    tar xf "$DOWNLOADS/$archive" -C "$source.partial" --strip-components=1 "$@"
    mv "$source.partial" "$source"
}

# Unpacks the sources of Linux, and sets LINUX to their directory.
fetch_linux() {
    fetch_source "https://cdn.kernel.org/pub/linux/kernel/v${LINUX_VERSION%%.*}.x/linux-$LINUX_VERSION.tar.xz" \
        "$LINUX_SHA256"
    LINUX=$DOWNLOADS/linux-$LINUX_VERSION
}
