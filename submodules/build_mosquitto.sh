#!/bin/bash

set -e

. ../env.sh

# The client library only (FPP's MQTT support), with TLS from GStreamer's
# OpenSSL.
cmake_install mosquitto mosquitto/build-mac \
    -DWITH_BROKER=OFF -DWITH_APPS=OFF -DWITH_CLIENTS=OFF -DWITH_PLUGINS=OFF \
    -DDOCUMENTATION=OFF -DWITH_STATIC_LIBRARIES=OFF -DWITH_LIB_CPP=OFF \
    -DWITH_CJSON=OFF -DWITH_TLS=ON -DWITH_TLS_PSK=ON -DWITH_SRV=OFF \
    "-DOPENSSL_ROOT_DIR=${FPP_GST}"
