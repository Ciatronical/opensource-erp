#!/bin/bash
#
# Stimmungsdienst des Handelssystems - Installer (FinBERT, lokal, CPU)
# ====================================================================
# Legt ein Python-venv an, installiert PyTorch (nur CPU) und transformers
# und laedt das Modell einmalig vor (nach ~/.cache/huggingface, ~440 MB).
#
# Verwendung:
#   cd backend/trading-sentiment && ./install.sh
#
set -euo pipefail

cd "$(dirname "$0")"

GREEN='\033[0;32m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'

echo -e "${BLUE}== Stimmungsdienst installieren ==${NC}"

command -v python3 >/dev/null || { echo "python3 fehlt"; exit 1; }

if [ ! -d ".venv" ]; then
    echo -e "${YELLOW}[1/3] Lege Python-venv an (.venv) ...${NC}"
    python3 -m venv .venv
fi

echo -e "${YELLOW}[2/3] Installiere PyTorch (CPU) und transformers ...${NC}"
./.venv/bin/pip install --upgrade pip >/dev/null
./.venv/bin/pip install --extra-index-url https://download.pytorch.org/whl/cpu -r requirements.txt

MODEL="${SENTIMENT_MODEL:-ProsusAI/finbert}"
echo -e "${YELLOW}[3/3] Lade Modell '${MODEL}' vor (einmalig) ...${NC}"
./.venv/bin/python -c "from transformers import AutoModelForSequenceClassification, AutoTokenizer; AutoTokenizer.from_pretrained('${MODEL}'); AutoModelForSequenceClassification.from_pretrained('${MODEL}'); print('Modell bereit')"

echo -e "${GREEN}Fertig.${NC}"
echo "Start (Vordergrund-Test):  ./.venv/bin/python sentiment-server.py"
echo "Als Dienst:                siehe install/oserp-trading-sentiment.service und README.md"
