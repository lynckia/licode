#!/usr/bin/env bash

set -e

SCRIPT=`pwd`/$0
FILENAME=`basename $SCRIPT`
PATHNAME=`dirname $SCRIPT`
ROOT=$PATHNAME/..
BUILD_DIR=$ROOT/build
CURRENT_DIR=`pwd`
NVM_CHECK="$PATHNAME"/checkNvm.sh

LIB_DIR=$BUILD_DIR/libdeps
PREFIX_DIR=$LIB_DIR/build/
FAST_MAKE=''

gcc_version=12

check_sudo(){
  if [ -z `command -v sudo` ]; then
    echo 'sudo is not available, will install it.'
    apt-get update -y
    apt-get install -qq sudo -y
  fi
}

parse_arguments(){
  while [ "$1" != "" ]; do
    case $1 in
      "--enable-gpl")
        ENABLE_GPL=true
        ;;
      "--cleanup")
        CLEANUP=true
        ;;
      "--fast")
        FAST_MAKE='-j4'
        ;;
    esac
    shift
  done
}

check_proxy(){
  if [ -z "$http_proxy" ]; then
    echo "No http proxy set, doing nothing"
  else
    echo "http proxy configured, configuring npm"
    npm config set proxy $http_proxy
  fi

  if [ -z "$https_proxy" ]; then
    echo "No https proxy set, doing nothing"
  else
    echo "https proxy configured, configuring npm"
    npm config set https-proxy $https_proxy
  fi
}

install_nvm_node() {
  if [ -d $LIB_DIR ]; then
    export NVM_DIR=$(readlink -f "$LIB_DIR/nvm")
    if [ ! -s "$NVM_DIR/nvm.sh" ]; then
      git clone https://github.com/creationix/nvm.git "$NVM_DIR"
      cd "$NVM_DIR"
      git checkout `git describe --abbrev=0 --tags --match "v[0-9]*" origin`
      cd "$CURRENT_DIR"
    fi
    . $NVM_CHECK
    nvm install
  else
    mkdir -p $LIB_DIR
    install_nvm_node
  fi
}

install_apt_deps(){
  sudo apt-get update -y
  # libatomic1 is needed for node 26 and it does not come with the base docker image
  sudo apt-get install -qq libatomic1 -y
  install_nvm_node
  nvm use
  npm install
  sudo apt-get install -qq python3-software-properties -y
  sudo apt-get install -qq software-properties-common -y
  sudo add-apt-repository ppa:ubuntu-toolchain-r/test -y
  sudo apt-get update -y
  echo "Installing gcc $gcc_version"
  sudo apt-get install -qq git make gcc-$gcc_version g++-$gcc_version python3-pip python3-venv libssl-dev pkg-config libglib2.0-dev rabbitmq-server curl autoconf libtool automake xz-utils gnupg -y
  sudo update-alternatives --install /usr/bin/gcc gcc /usr/bin/gcc-$gcc_version 60 --slave /usr/bin/g++ g++ /usr/bin/g++-$gcc_version
  echo "done"


  sudo chown -R `whoami` ~/.npm ~/tmp/ || true
}

install_mongodb(){
  local arch
  arch=$(uname -m)
  if [ "$arch" = "arm64" ]; then
    arch=aarch64
  fi
  if [ -d $LIB_DIR ]; then
    echo "Installing mongodb from tar ($arch)"
    sudo apt-get install -y libcurl4t64 openssl liblzma5
    local mongodb_tarball=mongodb-linux-${arch}-ubuntu2404-8.0.38.tgz
    wget -P $LIB_DIR "https://fastdl.mongodb.org/linux/${mongodb_tarball}"
    tar -zxvf "$LIB_DIR/${mongodb_tarball}" -C $LIB_DIR
    local mongodb_dir
    mongodb_dir=$(basename "$mongodb_tarball" .tgz)
    sudo ln -sf $LIB_DIR/${mongodb_dir}/bin/* /usr/local/bin/
  else
    mkdir -p $LIB_DIR
    install_mongodb
  fi
}

install_conan(){
  sudo python3 -m venv /opt/licode-tools
  sudo /opt/licode-tools/bin/pip install conan==1.62.0
  sudo ln -sf /opt/licode-tools/bin/conan /usr/local/bin/conan
}

install_cpplint(){
  sudo /opt/licode-tools/bin/pip install cpplint==1.5.4
  sudo ln -sf /opt/licode-tools/bin/cpplint /usr/local/bin/cpplint
}

install_cmake(){
  mkdir -p "$PREFIX_DIR"
  local cmake_version=3.31.12
  local cmake_arch
  local cmake_sha256
  case "$(uname -m)" in
    x86_64)
      cmake_arch=x86_64
      cmake_sha256=04c85c742484a490ee9deabab70c0af61b2592f99f768e87743f078366c1bbe2
      ;;
    aarch64|arm64)
      cmake_arch=aarch64
      cmake_sha256=846017cab38b185fd5050e1c09e081d71e92e517898521dd5b5483c987720074
      ;;
    *)
      echo "Unsupported architecture for CMake: $(uname -m)" >&2
      return 1
      ;;
  esac

  if [ ! -x "$PREFIX_DIR/bin/cmake" ]; then
    local cmake_installer="$LIB_DIR/cmake-${cmake_version}-linux-${cmake_arch}.sh"
    echo "Downloading CMake ${cmake_version} Linux ${cmake_arch} binary..."
    curl -fL -o "$cmake_installer" \
      "https://github.com/Kitware/CMake/releases/download/v${cmake_version}/cmake-${cmake_version}-linux-${cmake_arch}.sh"
    echo "${cmake_sha256}  ${cmake_installer}" | sha256sum --check
    sh "$cmake_installer" --skip-license --exclude-subdir --prefix="$PREFIX_DIR"
    rm -f "$cmake_installer"
  fi

  export CMAKE_CMD="$PREFIX_DIR/bin/cmake"
  export CMAKE_BIN="$PREFIX_DIR/bin/cmake"
  "$CMAKE_BIN" --version
}



download_openssl() {
  OPENSSL_VERSION=$1
  OPENSSL_MAJOR="${OPENSSL_VERSION%?}"
  echo "Downloading OpenSSL from https://www.openssl.org/source/$OPENSSL_MAJOR/openssl-$OPENSSL_VERSION.tar.gz"
  curl -OL https://www.openssl.org/source/openssl-$OPENSSL_VERSION.tar.gz
  tar -zxvf openssl-$OPENSSL_VERSION.tar.gz
  DOWNLOAD_SUCCESS=$?
  if [ "$DOWNLOAD_SUCCESS" -eq 1 ]
  then
    echo "Downloading OpenSSL from https://www.openssl.org/source/old/$OPENSSL_MAJOR/openssl-$OPENSSL_VERSION.tar.gz"
    curl -OL https://www.openssl.org/source/old/$OPENSSL_MAJOR/openssl-$OPENSSL_VERSION.tar.gz
    tar -zxvf openssl-$OPENSSL_VERSION.tar.gz
  fi
}

install_openssl(){
  if [ -d $LIB_DIR ]; then
    cd $LIB_DIR
    OPENSSL_VERSION=`node -pe process.versions.openssl`
    OPENSSL_VERSION=${OPENSSL_VERSION%+*}
    if [ ! -f ./openssl-$OPENSSL_VERSION.tar.gz ]; then
      download_openssl $OPENSSL_VERSION
      cd openssl-$OPENSSL_VERSION
      ./config --prefix=$PREFIX_DIR --openssldir=$PREFIX_DIR -fPIC
      make $FAST_MAKE -s V=0
      make install_sw
      # OpenSSL installs into lib (e.g. aarch64) or lib64 (e.g. x86_64).
      # Erizo expects libraries under build/libdeps/build/lib.
      if [ -d "${PREFIX_DIR}/lib64" ]; then
        mkdir -p "${PREFIX_DIR}/lib"
        cp -a "${PREFIX_DIR}/lib64/." "${PREFIX_DIR}/lib/"
      fi
    else
      echo "openssl already installed"
    fi
    cd $CURRENT_DIR
  else
    mkdir -p $LIB_DIR
    install_openssl
  fi
}

install_opus(){
  [ -d $LIB_DIR ] || mkdir -p $LIB_DIR
  cd $LIB_DIR
  if [ ! -f ./opus-1.1.tar.gz ]; then
    curl -L https://github.com/xiph/opus/archive/v1.1.tar.gz -o opus-1.1.tar.gz
    tar -zxvf opus-1.1.tar.gz
    cd opus-1.1
    ./autogen.sh
    ./configure --prefix=$PREFIX_DIR
    make $FAST_MAKE -s V=0
    make install
  else
    echo "opus already installed"
  fi
  cd $CURRENT_DIR
}

FFMPEG_VERSION=6.1.1
FFMPEG_TAG=n${FFMPEG_VERSION}

download_ffmpeg(){
  if [ ! -f ./${FFMPEG_TAG}.tar.gz ]; then
    curl -L -o ${FFMPEG_TAG}.tar.gz https://github.com/FFmpeg/FFmpeg/archive/refs/tags/${FFMPEG_TAG}.tar.gz
  fi
  tar -zxf ${FFMPEG_TAG}.tar.gz
}

install_mediadeps(){
  install_opus
  sudo apt-get -qq install nasm libvpx-dev libx264-dev
  if [ -d $LIB_DIR ]; then
    cd $LIB_DIR
    if [ ! -f ./${FFMPEG_TAG}.tar.gz ]; then
      download_ffmpeg
      cd FFmpeg-${FFMPEG_TAG}
      PKG_CONFIG_PATH=${PREFIX_DIR}/lib/pkgconfig ./configure \
        --prefix=$PREFIX_DIR --enable-shared --disable-static --enable-gpl \
        --enable-libvpx --enable-libx264 --enable-libopus --disable-doc --disable-programs
      make $FAST_MAKE -s V=0
      make install
    else
      echo "ffmpeg already installed"
    fi
    cd $CURRENT_DIR
  else
    mkdir -p $LIB_DIR
    install_mediadeps
  fi

}

install_mediadeps_nogpl(){
  install_opus
  sudo apt-get -qq install nasm libvpx-dev
  if [ -d $LIB_DIR ]; then
    cd $LIB_DIR
    if [ ! -f ./${FFMPEG_TAG}.tar.gz ]; then
      download_ffmpeg
      cd FFmpeg-${FFMPEG_TAG}
      PKG_CONFIG_PATH=${PREFIX_DIR}/lib/pkgconfig ./configure \
        --prefix=$PREFIX_DIR --enable-shared --disable-static \
        --enable-libvpx --enable-libopus --disable-doc --disable-programs
      make $FAST_MAKE -s V=0
      make install
    else
      echo "ffmpeg already installed"
    fi
    cd $CURRENT_DIR
  else
    mkdir -p $LIB_DIR
    install_mediadeps_nogpl
  fi
}

install_libsrtp(){
  if [ -d $LIB_DIR ]; then
    cd $LIB_DIR
    curl -o libsrtp-2.4.2.tar.gz https://codeload.github.com/cisco/libsrtp/tar.gz/v2.4.2
    tar -zxvf libsrtp-2.4.2.tar.gz
    cd libsrtp-2.4.2
    CFLAGS="-fPIC" ./configure --enable-openssl --prefix=$PREFIX_DIR --with-openssl-dir=$PREFIX_DIR
    make $FAST_MAKE -s V=0 && make uninstall && make install
    cd $CURRENT_DIR
  else
    mkdir -p $LIB_DIR
    install_libsrtp
  fi
}

install_libnice(){
  if [ -d $LIB_DIR ]; then
    cd $LIB_DIR
    if [ ! -f ./libnice-0.1.17.tar.gz ]; then
      curl -OL https://nice.freedesktop.org/releases/libnice-0.1.17.tar.gz
      tar -zxvf libnice-0.1.17.tar.gz
      cd libnice-0.1.17
      ./configure --prefix=$PREFIX_DIR
      make $FAST_MAKE -s V=0
      make install
    else
      echo "libnice already installed"
    fi
    cd $CURRENT_DIR
  else
    mkdir -p $LIB_DIR
    install_libnice
  fi
}

cleanup(){
  if [ -d $LIB_DIR ]; then
    (
      cd $LIB_DIR
      shopt -s nullglob
      rm -rf libsrtp* FFmpeg* n6* openssl* opus* mongodb*.tgz libnice*
    )
  fi
}

parse_arguments $*

mkdir -p $PREFIX_DIR

check_sudo
install_apt_deps
install_cmake
install_mongodb
install_conan
install_cpplint
check_proxy
install_openssl
install_libsrtp
install_opus
install_libnice

if [ "$ENABLE_GPL" = "true" ]; then
  install_mediadeps
else
  install_mediadeps_nogpl
fi

if [ "$CLEANUP" = "true" ]; then
  echo "Cleaning up..."
  cleanup
fi
