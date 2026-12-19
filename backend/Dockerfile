FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
WORKDIR /app
RUN groupadd --system azs && useradd --system --gid azs azs
COPY pyproject.toml ./
COPY azs ./azs
COPY alembic.ini ./
COPY migrations ./migrations
RUN pip install --no-cache-dir .
USER azs
EXPOSE 8000
CMD ["uvicorn", "azs.main:create_app", "--factory", "--host", "0.0.0.0", "--port", "8000", "--no-access-log"]
