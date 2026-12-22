#!/usr/bin/env bash

set -e

SCRIPT=`pwd`/$0
FILENAME=`basename $SCRIPT`
PATHNAME=`dirname $SCRIPT`
ROOT=$PATHNAME/..
NVM_CHECK="$ROOT"/scripts/checkNvm.sh
BUILD_DIR=$ROOT/build
CURRENT_DIR=`pwd`
DB_DIR="$BUILD_DIR"/db

. "$NVM_CHECK"
nvm use

check_result() {
  if [ "$1" -eq 1 ]
  then
    exit 1
  fi
}

install_nuve(){
  cd $ROOT/nuve
  ./installNuve.sh
  check_result $?
  cd $CURRENT_DIR
}

get_or_create_superservice_credentials(){
  local credentials
  credentials=$(node "$ROOT/scripts/helpers/createSuperService.js" "$dbURL" "${SERVID:-}" "${SERVKEY:-}")
  IFS=$'\t' read -r SERVID SERVKEY <<< "$credentials"
}

populate_mongo(){

  if ! pgrep mongod; then
    echo [licode] Starting mongodb
    if [ ! -d "$DB_DIR" ]; then
      mkdir -p "$DB_DIR"/db
    fi
    mongod --repair --dbpath $DB_DIR
    mongod --dbpath $DB_DIR --logpath $BUILD_DIR/mongo.log --fork
    sleep 5
  else
    echo [licode] mongodb already running
  fi

  dbURL=$(grep "config.nuve.dataBaseURL" "$PATHNAME/licode_default.js" | cut -d'"' -f 2)

  echo "[licode] Creating superservice credentials"
  get_or_create_superservice_credentials

  if [[ -z "$SERVID" && -z "$SERVKEY" ]]; then
    echo "We could not get or create superservice credentials"
    exit 1
  else
    echo "We got superservice credentials"
  fi


  if [ -f "$BUILD_DIR/mongo.log" ]; then
    echo "Mongo Logs: "
    cat $BUILD_DIR/mongo.log
  fi

  echo [licode] SuperService ID $SERVID
  echo [licode] SuperService KEY $SERVKEY
  cd "$BUILD_DIR"
  replacement="s/_auto_generated_ID_/${SERVID}/"
  sed "$replacement" "$PATHNAME/licode_default.js" > "$BUILD_DIR/licode_1.js"
  replacement="s/_auto_generated_KEY_/${SERVKEY}/"
  sed "$replacement" "$BUILD_DIR/licode_1.js" > "$ROOT/licode_config.js"
  rm "$BUILD_DIR/licode_1.js"
}

install_nuve
populate_mongo
