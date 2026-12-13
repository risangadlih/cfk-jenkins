# Image agent Jenkins cflt-tools

Image ini dipakai pod agent Jenkins untuk pipeline environment dev.

Isi tambahan:

- kubectl
- helm 3.x
- jq
- envsubst
- unzip

Base image sudah membawa git, curl, tar, dan openssl.

## Build offline

Siapkan build context di `work/agent-build/`:

```bash
mkdir -p work/agent-build
cp /usr/bin/kubectl work/agent-build/kubectl
cp /usr/bin/jq work/agent-build/jq
cp /usr/bin/envsubst work/agent-build/envsubst
cp /usr/bin/unzip work/agent-build/unzip
cp assets/tools/helm3/helm work/agent-build/helm
work/agent-build/helm version --short
chmod 0755 work/agent-build/kubectl work/agent-build/helm work/agent-build/jq work/agent-build/envsubst work/agent-build/unzip
```

Build dan push:

```bash
sudo podman build -t lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools -f assets/images/jenkins-agent/Dockerfile work/agent-build
sudo podman login --tls-verify=false -u admin -p "${REGISTRY_PASS}" lb-svr.playground.id:8082
sudo podman push --tls-verify=false lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools
```

Verifikasi:

```bash
sudo podman run --rm --entrypoint kubectl lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools version --client
sudo podman run --rm --entrypoint helm lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools version --short
sudo podman run --rm --entrypoint jq lb-svr.playground.id:8082/jenkins/inbound-agent:cflt-tools --version
```
