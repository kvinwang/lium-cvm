
chmod +x /usr/bin/containerd-shim-runc-v2
# TODO: pin digest
docker run --rm --privileged --pid=host --net=host -v /:/host kvin/dstack-sysbox-installer:latest
systemctl restart docker
