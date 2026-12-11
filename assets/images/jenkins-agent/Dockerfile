# Image agent Jenkins untuk pipeline Confluent Permata.
# Build offline dari base image Nexus dan binary lokal di work/agent-build.
FROM lb-svr.playground.id:8082/jenkins/inbound-agent:3385.vf1123fb_515da_-1

USER root
COPY kubectl /usr/local/bin/kubectl
COPY helm /usr/local/bin/helm
COPY jq /usr/local/bin/jq
COPY envsubst /usr/local/bin/envsubst
COPY unzip /usr/local/bin/unzip
COPY libjq.so.1 /usr/local/lib/libjq.so.1
COPY libonig.so.5 /usr/local/lib/libonig.so.5
ENV LD_LIBRARY_PATH=/usr/local/lib
RUN chmod 0755 /usr/local/bin/kubectl /usr/local/bin/helm /usr/local/bin/jq /usr/local/bin/envsubst /usr/local/bin/unzip
USER jenkins

LABEL org.opencontainers.image.title="cflt-tools" \
      org.opencontainers.image.description="Jenkins inbound-agent dengan kubectl, helm, jq, envsubst, unzip"
