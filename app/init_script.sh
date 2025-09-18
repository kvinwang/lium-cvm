
echo "INIT SCRIPT before dockerd"

touch .env
if [ -f .host-shared/.user-config ]; then
    cat .host-shared/.user-config | jq -j .env_file > .env
fi
# TODO: sanitize the .env file
source .env
HEX_HOTKEY_SS58_ADDRESS=$(echo -n $MINER_HOTKEY_SS58_ADDRESS | dstack-util hex)
dstack-util extend --event "LIUM_MINER_HOTKEY" --payload "$HEX_HOTKEY_SS58_ADDRESS"
