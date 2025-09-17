
echo "INIT SCRIPT before dockerd"

if [ -f .host-shared/.user-config ]; then
    cat .host-shared/.user-config | jq -j .env_file > .env
fi
