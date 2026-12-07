# The llama.cpp server image is chosen by install.sh for the detected GPU:
#   NVIDIA          -> ghcr.io/ggml-org/llama.cpp:server-cuda
#   AMD / Intel     -> ghcr.io/ggml-org/llama.cpp:server-vulkan
ARG LLAMA_IMAGE=ghcr.io/ggml-org/llama.cpp:server-vulkan
FROM ${LLAMA_IMAGE}

ENV LLAMA_CACHE=/models \
    HF_HOME=/models/hf
COPY linux/docker/llm-entrypoint.sh /usr/local/bin/llm-entrypoint.sh
RUN chmod +x /usr/local/bin/llm-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/llm-entrypoint.sh"]
