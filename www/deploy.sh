#!/bin/zsh
# Builds the web viewer from desktop/ into www/app/ and deploys the site.  zsh www/deploy.sh
set -e
cd ${0:A:h}/../desktop
npm ci --silent
npm run build --silent
rm -rf ../www/app
cp -R dist ../www/app
cd ../showcase
npm ci --silent
npm run build --silent
cd ../www
wrangler deploy
