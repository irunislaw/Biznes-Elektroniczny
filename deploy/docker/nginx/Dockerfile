# Nginx image for the cluster (deploy/stack.yaml), with the configuration inside. Build:
#   docker build --platform linux/amd64 -t <tag> deploy/docker/nginx
# The certificate, its key and the Mailpit password come from Docker secrets, not from the image.
FROM nginx:1.27-alpine@sha256:65645c7bb6a0661892a8b03b89d0743208a18dd2f3f17a54ef4b76fb8e2f2a10
LABEL org.opencontainers.image.source=https://github.com/irunislaw/Biznes-Elektroniczny
COPY default.conf /etc/nginx/conf.d/default.conf
