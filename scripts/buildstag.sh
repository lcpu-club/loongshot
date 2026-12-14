#!/bin/bash

SCRIPTSPATH=${SCRIPTSPATH:=$HOME/loongshot/scripts}
BUILDER=${BUILDER:=loong1}
BUILDDIR=${BUILDDIR:=/mnt/repos}
TESTING=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --stag)
            TESTING="-staging"
            shift
            ;;
        --test)
            TESTING="-testing"
            shift
            ;;
        --resume)
            RESUME="yes"
            shift
            ;;
        --save)
            SAVE="yes"
            shift
            ;;
        --nosync) # Don't sync package database
            shift
            SKIP="yes"
            ;;
        --nokde)
            shift
            NOKDE="--nokde"
            ;;
        *)
            shift
            ;;
    esac
done

# test gpg first
ssh -t $BUILDER "touch k; [[ -f k.sig ]] && rm k.sig; gpg --detach-sign k"
if [[ ! "$?" -eq 0 ]]; then
    exit 1
fi

if [[ ! -z "$TESTING" ]]; then
    REPOSWITCH=-${TESTING%ing}
fi

# One tasklist per repo family: 1 is extra/core, 2 testing, 3 staging.
case "$TESTING" in
    -testing) BUILDLIST=2 ;;
    -staging) BUILDLIST=3 ;;
    *)        BUILDLIST=1 ;;
esac

if [[ -z "$RESUME" ]]; then
    if [[ -z "$SKIP" ]]; then
        echo "Start to syncing database"
        ${SCRIPTSPATH}/compare86.py $REPOSWITCH -S
        ${SCRIPTSPATH}/dbinit.py -S
    fi
    # All packages should be build
    PKG=$(${SCRIPTSPATH}/compare86.py $REPOSWITCH -BEC | awk '{print $1}')

    # Filter out packages not to build
    # 1. Same version failed last time
    # 2. Blacklists
    # 3. KDE packages use upstream list
    PKG=$(echo $PKG | tr ' ' '\n' | ${SCRIPTSPATH}/filterpkg.py $REPOSWITCH --list $BUILDLIST $NOKDE)
    if [ $? -eq 1 ]; then
        # filterpkg.py may fail when insert_task fails
        exit 1
    fi
    echo $PKG | tr ' ' '\n' > today.lst
    echo "Start to ordering..."
    ./compare86.py -d ghc-libs > haskell_all.lst
    sed -i -e '/^ghc$/d' -e '/^ghc-libs$/d' haskell_all.lst
    grep -Fxf haskell_all.lst today.lst > haskell.lst
    grep -Fvxf haskell_all.lst today.lst > nonhaskell.lst
    NONHASKELL=$(timeout 50 ./genrebuild --dbpath ~/.cache/compare86/x86 `cat nonhaskell.lst` | tr ' ' ',')
    HASKELL=$(timeout 50 ./genrebuild --dbpath ~/.cache/compare86/x86 -H `cat haskell.lst` | tr ' ' ',')
    PKG="${NONHASKELL}${NONHASKELL:+${HASKELL:+,}}${HASKELL}"
    if [[ ! -z "$SAVE" ]]; then
        echo $PKG
        exit 1
    fi
    if [[ -z "$PKG" ]]; then
        exit 1
    fi
    # Add version parameters to packages that need to be built multiple times
    PKG=$(${SCRIPTSPATH}/addver.py $REPOSWITCH $PKG)
    ./dbcmd.py task --add "$PKG" $REPOSWITCH --list $BUILDLIST
    if [[ $? -ne 0 ]]; then
        exit 1
    fi
    # Entries listed in remove_list.lst were added above and are removed from
    # the queue again, e.g. cycle-breaking "pkg:nocheck" tasks.
    if [[ -f remove_list.lst ]]; then
        while IFS= read -r drop || [[ -n "$drop" ]]; do
            drop=${drop%%#*}
            [[ -z "$drop" ]] && continue
            if [[ ",$PKG," == *",$drop,"* ]]; then
                ./dbcmd.py task --remove "$drop" $REPOSWITCH --list $BUILDLIST
            fi
        done < remove_list.lst
    fi
fi

./buildbot.sh $REPOSWITCH --builder $BUILDER:$BUILDDIR --nostop -- --skippgpcheck

if [[ $? -eq 0 ]]; then
    cd /srv/http/build-repo/temp-extra${TESTING}/os/loong64
    $SCRIPTSPATH/move-repo.sh extra${TESTING}
    cd /srv/http/build-repo/temp-core${TESTING}/os/loong64
    $SCRIPTSPATH/move-repo.sh core${TESTING}
    # Only the staging directory is split per -staging/-testing run, like the
    # temp-* repos above: the published pool stays shared, all runs land there.
    DEBUG_POOL=/srv/http/debug-pool
    DEBUGSTAGE=/srv/http/build-repo/debug-pool${TESTING}
    cd "$DEBUGSTAGE" || exit 1
    for pkg in *.zst; do
        pkgname=${pkg%-debug-*}
        # remove older version
        rm -f $DEBUG_POOL/$pkgname-debug*
        mv $pkg{,.sig} $DEBUG_POOL
    done
    if [[ -z "$SKIP" ]]; then
        echo "Syncing database again"
        ${SCRIPTSPATH}/compare86.py -sTS
        ${SCRIPTSPATH}/dbinit.py -S
    fi
    if ls /srv/http/build-repo/temp-core${TESTING}/os/loong64/*.zst 2>/dev/null; then
        echo "WARNING: Remaining .zst files found in temp-core${TESTING}"
    fi
    if ls /srv/http/build-repo/temp-extra${TESTING}/os/loong64/*.zst 2>/dev/null; then
        echo "WARNING: Remaining .zst files found in temp-extra${TESTING}"
    fi
    ${SCRIPTSPATH}/compare86.py -l
    if [[ -f $SCRIPTSPATH/inform.sh ]]; then
        $SCRIPTSPATH/inform.sh "All tasks are done for list $BUILDLIST!"
    fi
fi
