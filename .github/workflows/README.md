# GitHub Actions Workflows

Votre CI/CD pipeline a été migrée de GitLab CI vers GitHub Actions.

## 📋 Workflows disponibles

### `ci-cd.yml` (Recommandé)
Pipeline complète en un seul fichier orchestrant tous les stages :
- **Lint** (6 jobs parallèles)
- **Test** (3 jobs avec services)  
- **Build** (Docker images & push ECR)
- **Deploy** (Preprod auto, Prod manuel, Rollback)

**Déclenchement** :
- `push` → `dev` : Lint + Test + Build + Auto-deploy preprod
- `push` → `main` : Lint + Test + Build + Manual deploy prod
- `push` → `feature/*` : Lint + Test seulement
- `pull_request` → `main` ou `dev` : Lint + Test seulement

### `lint.yml`
Jobs de linting séparés (optionnel pour modularité)

### `test.yml`
Jobs de test séparés (optionnel pour modularité)

### `build.yml`
Job de build ECR séparé (optionnel pour modularité)

### `deploy.yml`
Jobs de déploiement séparés (optionnel pour modularité)

### `finops.yml`
FinOps cleanup job manuel (optionnel)

## 🚀 Utilisation

### Pour la première fois

1. **Configurer les secrets** (GitHub → Settings → Secrets and variables):
   ```
   AWS_ACCESS_KEY_ID              (ou AWS_ROLE_ARN pour OIDC)
   AWS_SECRET_ACCESS_KEY
   EC2_PREPROD_INSTANCE_IDS
   EC2_PROD_INSTANCE_IDS
   ALB_PREPROD_TARGET_GROUP_ARN
   ALB_PROD_TARGET_GROUP_ARN
   ...etc (voir MIGRATION_GITLAB_TO_GITHUB_ACTIONS.md)
   ```

2. **Tester sur une branche feature**:
   ```bash
   git checkout -b feature/test
   git push origin feature/test
   # Aller sur GitHub → Actions pour voir le workflow
   ```

3. **Merger vers `dev` pour test preprod**:
   ```bash
   git checkout dev
   git merge feature/test
   git push origin dev
   # Auto-deploy vers preprod
   ```

## 📊 Statut du workflow

Les workflows s'affichent dans :
- **GitHub Web** : Repository → Actions tab
- **VS Code** : GitHub PR extension (si installée)
- **Commit/PR** : Statuses en bas de la page

## 🔄 Modularité

Vous avez deux approches au choix :

### Option A : Pipeline centralisée (Recommandé)
Gardez seulement `ci-cd.yml` et supprimez les autres.
```bash
# Garder
.github/workflows/ci-cd.yml

# Supprimer
.github/workflows/lint.yml
.github/workflows/test.yml
.github/workflows/build.yml
.github/workflows/deploy.yml
.github/workflows/finops.yml
```

### Option B : Workflows modulaires
Gardez tous les fichiers pour découper les responsabilités.
Utilisez `workflow_run` pour orchestrer les déclenchements.

## 🆘 FAQ

**Q: Comment courir les tests localement ?**
```bash
# Backend tests
cd backend && pnpm install && npm test

# Frontend tests  
cd frontend && pnpm install && pnpm exec eslint .
```

**Q: Comment vérifier les logs du workflow ?**
- GitHub web → Actions → Cliquer sur le workflow run
- Chaque job est dépliable avec ses étapes

**Q: Comment déployer manuellement en prod ?**
- GitHub web → Actions → ci-cd.yml → Run workflow
- Choisir la branche `main`
- Le deployment sera manuel (cf. `environment.name: production`)

**Q: Où sont les anciens fichiers GitLab CI ?**
- `devops/ci/gitlab/` (gardez pour référence)
- Vous pouvez les archiver ou les supprimer

## 📚 Ressources

- [GitHub Actions Docs](https://docs.github.com/en/actions)
- [AWS OIDC Setup](https://docs.github.com/en/actions/deployment/security-hardening-your-deployments/about-security-hardening-with-openid-connect)
- [Docker Compose in Actions](https://github.com/docker/setup-buildx-action)

---

**À faire** : Lire `MIGRATION_GITLAB_TO_GITHUB_ACTIONS.md` pour la configuration complète ! 📖
