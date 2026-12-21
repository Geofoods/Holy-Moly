FROM python:3.12-slim

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY coop_relay.py .

ENV PORT=8790
EXPOSE 8790

CMD ["python", "coop_relay.py", "--host", "0.0.0.0"]
