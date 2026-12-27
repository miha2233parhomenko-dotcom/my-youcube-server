FROM ghcr.io/cc-youcube/youcube:latest

ENV HOST=0.0.0.0
ENV NO_FAST=True
ENV DISABLE_OPENCL=True

CMD ["sh", "-c", "PORT=${PORT:-5000} python src/youcube.py"]
