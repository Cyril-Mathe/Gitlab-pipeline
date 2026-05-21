# Migration GitLab CI → GitHub Actions

Votre pipeline GitLab a été migrée vers GitHub Actions ! 📦

## 📋 Vue d'ensemble

Votre nouvelle pipeline GitHub Actions contient :

| Stage | Jobs GitLab | Jobs GitHub Actions |
|-------|-------------|-------------------|
| **Lint** | 6 jobs | lint-compose, lint-hadolint, lint-yaml, lint-shell, lint-backend, lint-eslint |
| **Test** | 3 jobs | test-unit-backend, test-unit-frontend, test-integration |
| **Build** | 2 jobs | build (push ECR), test-images (scan Trivy) |
| **Deploy** | 3 jobs | deploy-preprod, deploy-prod, rollback-prod |
| **FinOps** | 1 job | finops-cleanup (manuel) |

## 🚀 Fichiers créés

```
.github/workflows/
├── ci-cd.yml          ← Pipeline principale (lint → test → build → deploy)
├── lint.yml           ← Linting jobs (réutilisable)
├── test.yml           ← Tests jobs (réutilisable)
├── build.yml          ← Build & push ECR (réutilisable)
├── deploy.yml         ← Deployments (réutilisable)
└── finops.yml         ← FinOps cleanup (réutilisable)
```

**Recommendation** : Utilisez `ci-cd.yml` (pipeline complète en un seul fichier) ou les fichiers individuels pour plus de modularité.

## 🔐 Secrets et Variables à configurer

### Dans GitHub Repository Settings → Secrets and variables → Actions

#### Secrets (informations sensibles)
```
AWS_ACCESS_KEY_ID              # AWS access key (si pas OIDC)
AWS_SECRET_ACCESS_KEY          # AWS secret key (si pas OIDC)
AWS_ROLE_ARN                   # ARN du rôle IAM pour OIDC (recommandé)
AWS_ACCOUNT_ID                 # ID du compte AWS

EC2_PREPROD_INSTANCE_IDS       # Comma-separated instance IDs (preprod)
EC2_PROD_INSTANCE_IDS          # Comma-separated instance IDs (prod)
ALB_PREPROD_TARGET_GROUP_ARN   # ARN du target group (preprod)
ALB_PROD_TARGET_GROUP_ARN      # ARN du target group (prod)
EC2_DEPLOY_CONTAINER_NAME      # Nom du container (ex: backend)
EC2_HOST_PORT                  # Port de l'hôte EC2
EC2_PROD_CONTAINER_NAME        # Nom du container (prod)
EC2_PROD_HOST_PORT             # Port de l'hôte EC2 (prod)
EC2_PREVIOUS_IMAGE_TAG         # Tag d'image précédent pour rollback (commit SHA)

S3_LOG_BUCKET                  # Bucket S3 pour les logs
CI_CLOUDWATCH_LOG_GROUP        # CloudWatch log group

FINOPS_ECR_KEEP_COUNT          # Nombre d'images ECR à garder (default: 10)
FINOPS_ECR_DELETE_UNTAGGED     # Supprimer images sans tag (true/false)
FINOPS_S3_RETENTION_DAYS       # Rétention S3 en jours (default: 30)
FINOPS_S3_ENVIRONMENTS         # Environnements (default: preprod,prod)
FINOPS_LOG_RETENTION_DAYS      # Rétention CloudWatch (default: 14)
```

#### Variables (non-sensibles)
```
AWS_REGION                     # Region AWS (ex: eu-west-3)
ECR_REPOSITORY_NAMESPACE       # Namespace ECR (ex: gr4/aws-hetic)
COMPOSE_PROJECT_NAME           # Nom du projet compose (ex: hetic-gr4)
```

## 📊 Déclenchement automatique

| Branch | Event | Action |
|--------|-------|--------|
| `dev` | `push` | Lint → Test → Build → **Auto deploy preprod** |
| `main` | `push` | Lint → Test → Build → ⚠️ **Manual prod deploy** |
| `feature/*` | `push` | Lint → Test (pas de build/deploy) |
| `main`, `dev` | `pull_request` | Lint → Test (pas de build/deploy) |

## 🔑 Configuration OIDC (Recommandé)

Au lieu d'utiliser des clés d'accès AWS, utilisez OIDC pour plus de sécurité :

### 1. Créer un fournisseur OIDC dans AWS

```bash
# Via console AWS ou :
aws iam create-open-id-connect-provider \
  --url https://token.actions.githubusercontent.com \
  --client-id-list sts.amazonaws.com \
  --thumbprint-list 6938fd4d98bab03faadb97b34396831e3780aea1
```

### 2. Créer un rôle IAM avec confiance OIDC

```bash
# Trust relationship JSON
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": {
        "Federated": "arn:aws:iam::ACCOUNT_ID:oidc-provider/token.actions.githubusercontent.com"
      },
      "Action": "sts:AssumeRoleWithWebIdentity",
      "Condition": {
        "StringEquals": {
          "token.actions.githubusercontent.com:aud": "sts.amazonaws.com",
          "token.actions.githubusercontent.com:sub": "repo:OWNER/REPO:ref:refs/heads/main"
        }
      }
    }
  ]
}
```

### 3. Ajouter le secret GitHub
```
AWS_ROLE_ARN = arn:aws:iam::ACCOUNT_ID:role/GitHubActionsRole
```

## 🔄 Comparaison GitLab CI ↔ GitHub Actions

| Feature | GitLab CI | GitHub Actions |
|---------|-----------|----------------|
| Configuration | `.gitlab-ci.yml` | `.github/workflows/*.yml` |
| Variables | `variables:` | `env:` + `secrets.` |
| OIDC | Token globale `$GITLAB_OIDC_TOKEN` | ID Token par job (`permissions.id-token`) |
| Services | Directs avec `services:` | Séparés avec `services:` |
| Artefacts | `artifacts:` | `actions/upload-artifact` |
| Rapports | Intégrés (`reports:`) | Action `EnricoMi/publish-unit-test-result-action` |
| Conditions | `rules:` | `if:` conditions |
| Etapes | `stage:` + `needs:` | Jobs séquentiels + `needs:` |
| Pull Requests | Auto sur `merge_request_event` | Auto sur `pull_request` |

## 🚦 Différences clés à noter

### 1. **Pull Requests**
- GitLab : `$CI_PIPELINE_SOURCE == "merge_request_event"`
- GitHub : `pull_request` en event

### 2. **Branche par défaut**
- GitLab : `$CI_DEFAULT_BRANCH`
- GitHub : `refs/heads/main` (hardcoded ou `github.ref`)

### 3. **Variables d'environnement**
- GitLab : `$CI_COMMIT_SHORT_SHA`, `$CI_COMMIT_BRANCH`
- GitHub : `${{ github.sha }}`, `${{ github.ref_name }}`

### 4. **Dépendances entre jobs**
- GitLab : `needs:` + `dependencies:`
- GitHub : `needs:` seul (plus simple)

## 📝 Étapes de migration complète

### ✅ Déjà fait :
1. ✓ Création des workflows GitHub Actions
2. ✓ Adaptation de la structure des jobs
3. ✓ Configuration OIDC compatible

### À faire :
1. [ ] Configurer les secrets GitHub (voir section précédente)
2. [ ] Tester sur une branche `feature/*` d'abord
3. [ ] Valider que les déploiements fonctionnent
4. [ ] Désactiver la pipeline GitLab dans le repo
5. [ ] Archiver les fichiers GitLab (garder pour référence)

## 🧪 Test rapide

Pour tester sans action complète :

```bash
# 1. Créer une branche feature
git checkout -b feature/test-actions

# 2. Modifier quelque chose
echo "test" >> README.md

# 3. Commit et push
git add . && git commit -m "test actions" && git push origin feature/test-actions

# 4. Vérifier les actions GitHub
# → Allez sur GitHub → Actions → Voir le workflow en cours
```

## 🆘 Troubleshooting

### Problem: "Secrets not found"
**Solution** : Vérifiez les noms des secrets (case-sensitive) dans Settings → Secrets

### Problem: "AWS credentials error"
**Solutions** :
1. OIDC : Vérifiez le trust relationship du rôle IAM
2. Static : Vérifiez `AWS_ACCESS_KEY_ID` et `AWS_SECRET_ACCESS_KEY`
3. Permissions : Vérifiez IAM policy du rôle

### Problem: "Déploiement ne se déclenche pas"
**Solution** : Vérifiez les conditions `if:` et `needs:` du job

### Problem: "Actions timeout"
**Solution** : Augmentez le timeout ou divisez les jobs

## 📚 Ressources

- [GitHub Actions Documentation](https://docs.github.com/en/actions)
- [AWS OIDC Configuration](https://docs.github.com/en/actions/deployment/security-hardening-your-deployments/about-security-hardening-with-openid-connect)
- [Docker Compose Action](https://github.com/docker/compose-action)

## 🎯 Prochaines étapes optionnelles

1. **Slack notifications** : Ajouter une action pour notifier Slack
2. **Code scanning** : Ajouter CodeQL ou SAST
3. **Dependency updates** : Configurer Dependabot
4. **Release automation** : Automatiser les releases avec `softprops/action-gh-release`

---

**Questions ?** Consultez les logs des actions GitHub pour debug détaillé ! 🔍
