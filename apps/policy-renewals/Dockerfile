FROM python:3.13-slim@sha256:8ecf205d1da0963036b80808e1d91b2a92c6eb305ecf9e663b5b4934e33d0f1f
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 PORT=8080
WORKDIR /app
COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt
COPY renewals ./renewals
USER 10001
# One-shot run (Azure Container Apps Job). Function Compute overrides this with renewals.fc_server.
CMD ["python", "-m", "renewals.job"]
