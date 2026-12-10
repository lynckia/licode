#!/usr/bin/env bash

set -e

SCRIPT=`pwd`/$0
FILENAME=`basename $SCRIPT`
ROOT=`dirname $SCRIPT`
LICODE_ROOT="$ROOT"/..
CURRENT_DIR=`pwd`
NVM_CHECK="$LICODE_ROOT"/scripts/checkNvm.sh

. $NVM_CHECK

nvm use

echo [spine] Installing node_modules for Spine

npm install --loglevel error

echo [spine] Done, node_modules installed

cd ../erizo_controller/erizoClient/

# Webpack 4's Terser cache uses MD4, disabled by default in OpenSSL 3.
case " ${NODE_OPTIONS:-} " in
  *" --openssl-legacy-provider "*) ;;
  *) NODE_OPTIONS="${NODE_OPTIONS:+$NODE_OPTIONS }--openssl-legacy-provider" ;;
esac
export NODE_OPTIONS

$LICODE_ROOT/node_modules/.bin/gulp erizofc

echo [spine] Done, erizofc.js compiled
