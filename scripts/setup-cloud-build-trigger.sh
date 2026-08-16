#!/usr/bin/env bash
set -euo pipefail

# Cloud Build GitHubトリガー作成（冪等）
# Usage: setup-cloud-build-trigger.sh <PROJECT_ID> <GITHUB_REPO_NAME> <TRIGGER_NAME>

PROJECT_ID="${1:?PROJECT_ID is required}"
GITHUB_REPO_NAME="${2:?GITHUB_REPO_NAME is required}"
TRIGGER_NAME="${3:-${GITHUB_REPO_NAME}-deploy}"

info() { echo -e "\033[1;34m[INFO]\033[0m $*"; }
success() { echo -e "\033[1;32m[OK]\033[0m $*"; }
warn() { echo -e "\033[1;33m[WARN]\033[0m $*"; }
error() { echo -e "\033[1;31m[ERROR]\033[0m $*" >&2; }

# GitHubオーナー取得（環境変数 > gh CLI）
if [[ -z "${GITHUB_OWNER:-}" ]]; then
  GITHUB_OWNER=$(gh api user --jq '.login' 2>/dev/null) || {
    echo "Error: GitHubユーザーを取得できませんでした"
    echo "  環境変数 GITHUB_OWNER を設定するか、gh auth login を実行してください"
    exit 1
  }
fi

info "Cloud Buildトリガーを作成中..."
info "  プロジェクト: ${PROJECT_ID}"
info "  リポジトリ:   ${GITHUB_OWNER}/${GITHUB_REPO_NAME}"
info "  トリガー名:   ${TRIGGER_NAME}"

gcloud config set project "${PROJECT_ID}"

# 既存トリガーの確認。対象プロジェクトには、このデプロイ用のトリガーだけを
# 1つだけ置く。Console が作る rmgpgab-* 等の重複トリガーを自動で増やさない。
if ! EXISTING_TRIGGERS=$(gcloud builds triggers list --project="${PROJECT_ID}" \
    --format="value(name)" 2>&1); then
  error "既存Cloud Buildトリガーを取得できませんでした: ${EXISTING_TRIGGERS}"
  exit 1
fi
EXISTING_TRIGGER_COUNT=$(printf '%s\n' "${EXISTING_TRIGGERS}" | sed '/^$/d' | wc -l | tr -d ' ')

if gcloud builds triggers describe "${TRIGGER_NAME}" \
    --region=global --format="value(name)" 2>/dev/null; then
  if [[ "${EXISTING_TRIGGER_COUNT}" != "1" ]]; then
    error "Cloud Buildトリガーが ${EXISTING_TRIGGER_COUNT} 件あります。重複ビルドによる費用増を防ぐため中止しました。"
    printf '%s\n' "${EXISTING_TRIGGERS}" | sed '/^$/d' >&2
    exit 1
  fi
  warn "トリガー ${TRIGGER_NAME} は唯一のトリガーとして既に存在します（スキップ）"
else
  if [[ "${EXISTING_TRIGGER_COUNT}" != "0" ]]; then
    error "既存Cloud Buildトリガーが ${EXISTING_TRIGGER_COUNT} 件あります。重複ビルドによる費用増を防ぐため新規作成を中止しました。"
    printf '%s\n' "${EXISTING_TRIGGERS}" | sed '/^$/d' >&2
    exit 1
  fi

  # GitHub接続の確認
  info "GitHub接続を確認中..."
  info "注意: Cloud Buildの GitHub接続が未設定の場合は、"
  info "  GCPコンソールから手動で接続を設定してください:"
  info "  https://console.cloud.google.com/cloud-build/triggers;region=global/connect?project=${PROJECT_ID}"
  echo ""

  # トリガー作成
  gcloud builds triggers create github \
    --name="${TRIGGER_NAME}" \
    --repo-name="${GITHUB_REPO_NAME}" \
    --repo-owner="${GITHUB_OWNER}" \
    --branch-pattern="^main$" \
    --build-config="cloudbuild.yaml" \
    --region=global \
    2>/dev/null && {
    FINAL_TRIGGER_COUNT=$(gcloud builds triggers list --project="${PROJECT_ID}" \
      --format="value(name)" | sed '/^$/d' | wc -l | tr -d ' ')
    if [[ "${FINAL_TRIGGER_COUNT}" != "1" ]]; then
      error "トリガー作成後の件数が ${FINAL_TRIGGER_COUNT} 件です。重複を解消するまでデプロイを行わないでください。"
      exit 1
    fi
    success "唯一のトリガー ${TRIGGER_NAME} を作成しました"
  } || {
    warn "トリガーの自動作成に失敗しました"
    info "GCPコンソールから手動で作成してください:"
    info "  https://console.cloud.google.com/cloud-build/triggers?project=${PROJECT_ID}"
    info ""
    info "設定値:"
    info "  名前: ${TRIGGER_NAME}"
    info "  リポジトリ: ${GITHUB_OWNER}/${GITHUB_REPO_NAME}"
    info "  ブランチ: ^main$"
    info "  構成ファイル: cloudbuild.yaml"
  }
fi

echo ""
success "Cloud Buildトリガー設定が完了しました"
