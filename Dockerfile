# Glama / registry introspection image: stdio bridge only.
# It lists the real tools; desktop control stays on the owner's machine
# behind approval, so calls here return a clear locked/unavailable error.
FROM python:3.12-slim
WORKDIR /app
COPY bridge.py cua-server.py ./
ENTRYPOINT ["python3", "bridge.py"]
