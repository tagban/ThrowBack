#!/bin/bash
# Copy the source to ~/hotline on a PowerPC Mac (tar over ssh; Leopard's rsync is too old to
# rely on). G5 names a command that runs its argument there, e.g. G5="ssh user@g5.local".
set -e
cd "$(dirname "$0")/.."
G5=${G5:-../rust-ppc/tools/g5}
tar cf - --exclude build --exclude devtools --exclude testserver --exclude '.DS_Store' \
  Makefile $( [ -f NOTES.md ] && echo NOTES.md ) core app tools $( [ -d ThrowBack.xcodeproj ] && echo ThrowBack.xcodeproj ) |
  $G5 'mkdir -p ~/hotline && cd ~/hotline && tar xf -'
