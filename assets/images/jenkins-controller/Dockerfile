# Image controller Jenkins Permata: plugin pinned, tidak mengunduh plugin saat install.
FROM lb-svr.playground.id:8082/jenkins/jenkins:2.580.1-jdk21
COPY plugins.txt /usr/share/jenkins/ref/plugins.txt
RUN jenkins-plugin-cli --plugin-file /usr/share/jenkins/ref/plugins.txt
