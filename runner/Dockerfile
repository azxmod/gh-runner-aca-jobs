# Self-hosted GitHub Actions runner for Azure Container Apps jobs.
#
# Base image: the official runner image built from https://github.com/actions/runner
# (ghcr.io/actions/actions-runner). It contains the runner, git, curl, jq, sudo
# and runs as the non-root user "runner" (uid 1001, passwordless sudo).
#
# NOTE: Azure Container Apps can't run Docker-in-Docker, so steps that call `docker`
# (including container actions and `services:`) fail on this runner.


# Keep this tag literal so Dependabot can bump it.
FROM ghcr.io/actions/actions-runner:2.338.2

USER root

# openssl is needed by entrypoint.sh to sign the GitHub App JWT.
RUN apt-get update \
    && apt-get install -y --no-install-recommends openssl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# Add the tools your workflows need here. Examples:
#
# RUN apt-get update && apt-get install -y --no-install-recommends \
#       build-essential zip python3 python3-pip \
#     && rm -rf /var/lib/apt/lists/*
#
# Azure CLI:
# RUN curl -sL https://aka.ms/InstallAzureCLIDeb | bash
#
# Install scripts used for GitHub-hosted runners live in
# https://github.com/actions/runner-images/tree/main/images/ubuntu/scripts/build
# and can be adapted. See docs/custom-images.md.
# ---------------------------------------------------------------------------

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 755 /usr/local/bin/entrypoint.sh

USER runner
WORKDIR /home/runner
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
