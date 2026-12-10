#!/bin/bash
set -e
# Synchronize eQual
git pull
# Synchronize packages
git -C packages fetch
git -C packages reset --hard "@{u}"
./equal.run --do=init_package --package=core --force=true
./equal.run --do=init_package --package=identity --force=true
./equal.run --do=init_package --package=sale --force=true
./equal.run --do=init_package --package=finance --force=true
./equal.run --do=init_package --package=hr --force=true
./equal.run --do=init_package --package=communication --force=true
./equal.run --do=init_package --package=purchase --force=true
./equal.run --do=init_package --package=documents --force=true
./equal.run --do=init_package --package=realestate --force=true
./equal.run --do=init_package --package=infra --force=true
./equal.run --do=init_package --package=fmt --force=true
./equal.run --do=init_app --app=app --package=fmt --force=true
./equal.run --do=init_app --app=portal --package=fmt --force=true
./equal.run --do=init_updates --package=core
./equal.run --do=init_updates --package=fmt
