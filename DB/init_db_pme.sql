-- =========================================================
-- Demo "Reporting LibreOffice Base" sur PostgreSQL
-- Schéma + données + vues pour rapports
-- =========================================================

BEGIN;

-- 0) Schéma isolé
DROP SCHEMA IF EXISTS demo_base CASCADE;
CREATE SCHEMA demo_base;
SET search_path TO demo_base;

-- 1) Tables
CREATE TABLE client (
    id              BIGSERIAL PRIMARY KEY,
    nom             TEXT NOT NULL,
    email           TEXT,
    telephone       TEXT,
    adresse         TEXT,
    ville           TEXT,
    province        TEXT,
    code_postal     TEXT,
    cree_le         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE produit (
    id              BIGSERIAL PRIMARY KEY,
    sku             TEXT NOT NULL UNIQUE,
    nom             TEXT NOT NULL,
    categorie       TEXT NOT NULL,
    prix_vente      NUMERIC(12,2) NOT NULL CHECK (prix_vente >= 0),
    cout            NUMERIC(12,2) NOT NULL CHECK (cout >= 0),
    actif           BOOLEAN NOT NULL DEFAULT true,
    cree_le         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE commande (
    id              BIGSERIAL PRIMARY KEY,
    client_id       BIGINT NOT NULL REFERENCES client(id) ON DELETE RESTRICT,
    no_commande     TEXT NOT NULL UNIQUE,
    date_commande   DATE NOT NULL,
    statut          TEXT NOT NULL CHECK (statut IN ('BROUILLON','CONFIRMEE','ANNULEE')),
    tps_taux        NUMERIC(6,4) NOT NULL DEFAULT 0.0500,
    tvq_taux        NUMERIC(6,4) NOT NULL DEFAULT 0.09975,
    sous_total      NUMERIC(12,2) NOT NULL DEFAULT 0,
    tps             NUMERIC(12,2) NOT NULL DEFAULT 0,
    tvq             NUMERIC(12,2) NOT NULL DEFAULT 0,
    total           NUMERIC(12,2) NOT NULL DEFAULT 0,
    note            TEXT,
    cree_le         TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE ligne_commande (
    id              BIGSERIAL PRIMARY KEY,
    commande_id     BIGINT NOT NULL REFERENCES commande(id) ON DELETE CASCADE,
    produit_id      BIGINT NOT NULL REFERENCES produit(id) ON DELETE RESTRICT,
    quantite        INT NOT NULL CHECK (quantite > 0),
    prix_unitaire   NUMERIC(12,2) NOT NULL CHECK (prix_unitaire >= 0),
    cout_unitaire   NUMERIC(12,2) NOT NULL CHECK (cout_unitaire >= 0)
);

CREATE TABLE paiement (
    id              BIGSERIAL PRIMARY KEY,
    commande_id     BIGINT NOT NULL REFERENCES commande(id) ON DELETE CASCADE,
    date_paiement   DATE NOT NULL,
    montant         NUMERIC(12,2) NOT NULL CHECK (montant >= 0),
    methode         TEXT NOT NULL CHECK (methode IN ('CARTE','VIREMENT','PAYPAL','COMPTANT')),
    reference_ext   TEXT
);

-- Indexes (utile pour requêtes/rapports)
CREATE INDEX ix_commande_client_date ON commande (client_id, date_commande);
CREATE INDEX ix_ligne_commande_commande ON ligne_commande (commande_id);
CREATE INDEX ix_ligne_commande_produit ON ligne_commande (produit_id);
CREATE INDEX ix_paiement_commande ON paiement (commande_id);

-- 2) Données (seed pseudo-aléatoire)
SELECT setseed(0.42);

-- 2.1 Clients (200)
INSERT INTO client (nom, email, telephone, adresse, ville, province, code_postal)
SELECT
    'Client ' || lpad(gs::text, 4, '0') AS nom,
    'client' || gs::text || '@exemple.com' AS email,
    '+1-819-' || lpad((1000000 + (random() * 8999999)::int)::text, 7, '0') AS telephone,
    (10 + (random()*990)::int)::text || ' rue Principale' AS adresse,
    (ARRAY['Montréal','Québec','Sherbrooke','Drummondville','Trois-Rivières','Gatineau','Laval'])[(1 + floor(random()*7))::int] AS ville,
    'QC' AS province,
    (ARRAY['J2B 1A1','H2X 3Y7','G1V 2M2','J0H 1A0','G9A 5E1','J8X 1A1','H7N 2P3'])[(1 + floor(random()*7))::int] AS code_postal
FROM generate_series(1, 200) gs;

-- 2.2 Produits (80)
WITH cats AS (
    SELECT unnest(ARRAY['Câbles','Périphériques','Réseau','Stockage','Écrans','Accessoires','Audio']) AS categorie
)
INSERT INTO produit (sku, nom, categorie, prix_vente, cout, actif)
SELECT
    'SKU-' || lpad(gs::text, 5, '0') AS sku,
    'Produit ' || lpad(gs::text, 3, '0') AS nom,
    (SELECT categorie FROM cats ORDER BY random() LIMIT 1) AS categorie,
    round((5 + random()*495)::numeric, 2) AS prix_vente,
    round((2 + random()*300)::numeric, 2) AS cout,
    (random() > 0.05) AS actif
FROM generate_series(1, 80) gs;

-- 2.3 Commandes (1000) sur les 365 derniers jours
INSERT INTO commande (client_id, no_commande, date_commande, statut, note)
SELECT
    (1 + floor(random()*200))::bigint AS client_id,
    'CMD-' || to_char(date '2025-01-01' + (random()*365)::int, 'YYYYMMDD') || '-' || lpad(gs::text, 4, '0') AS no_commande,
    (current_date - (random()*365)::int) AS date_commande,
    (CASE
        WHEN random() < 0.10 THEN 'ANNULEE'
        WHEN random() < 0.25 THEN 'BROUILLON'
        ELSE 'CONFIRMEE'
     END) AS statut,
    (CASE WHEN random() < 0.15 THEN 'Livraison express demandée' ELSE NULL END) AS note
FROM generate_series(1, 1000) gs;

-- 2.4 Lignes de commande (5000)
-- On fixe exactement 5000 lignes, réparties sur 1000 commandes.
INSERT INTO ligne_commande (commande_id, produit_id, quantite, prix_unitaire, cout_unitaire)
SELECT
    (1 + floor(random()*1000))::bigint AS commande_id,
    (1 + floor(random()*80))::bigint AS produit_id,
    (1 + floor(random()*5))::int AS quantite,
    p.prix_vente AS prix_unitaire,
    p.cout AS cout_unitaire
FROM generate_series(1, 5000) gs
JOIN LATERAL (
    SELECT prix_vente, cout
    FROM produit
    WHERE id = (1 + floor(random()*80))::bigint
) p ON true;

-- 3) Recalcul des totaux (sous_total, taxes, total)
UPDATE commande c
SET
    sous_total = COALESCE(x.sous_total, 0),
    tps = round(COALESCE(x.sous_total, 0) * c.tps_taux, 2),
    tvq = round(COALESCE(x.sous_total, 0) * c.tvq_taux, 2),
    total = round(
        COALESCE(x.sous_total, 0)
        + (COALESCE(x.sous_total, 0) * c.tps_taux)
        + (COALESCE(x.sous_total, 0) * c.tvq_taux),
        2
    )
FROM (
    SELECT commande_id, round(SUM(quantite * prix_unitaire), 2) AS sous_total
    FROM ligne_commande
    GROUP BY commande_id
) x
WHERE x.commande_id = c.id;

-- Pour les commandes annulées, on met les totaux à 0 (ça aide les rapports)
UPDATE commande
SET sous_total = 0, tps = 0, tvq = 0, total = 0
WHERE statut = 'ANNULEE';

-- 4) Paiements : ~80% des commandes CONFIRMEE payées
INSERT INTO paiement (commande_id, date_paiement, montant, methode, reference_ext)
SELECT
    c.id,
    (c.date_commande + (1 + floor(random()*14))::int) AS date_paiement,
    c.total AS montant,
    (ARRAY['CARTE','VIREMENT','PAYPAL','COMPTANT'])[(1 + floor(random()*4))::int] AS methode,
    'PAY-' || c.no_commande
FROM commande c
WHERE c.statut = 'CONFIRMEE'
  AND c.total > 0
  AND random() < 0.80;

-- VIEWS ------------------------------------------------
-- 5.1 Détail "facture" (1 commande) : en-tête + lignes
CREATE OR REPLACE VIEW v_facture_detail AS
SELECT
    c.id                     AS commande_id,
    c.no_commande,
    c.date_commande,
    c.statut,
    cl.nom                   AS client_nom,
    cl.email                 AS client_email,
    cl.telephone             AS client_telephone,
    cl.adresse               AS client_adresse,
    cl.ville                 AS client_ville,
    cl.province              AS client_province,
    cl.code_postal           AS client_code_postal,
    lc.id                    AS ligne_id,
    p.sku                    AS produit_sku,
    p.nom                    AS produit_nom,
    p.categorie              AS produit_categorie,
    lc.quantite,
    lc.prix_unitaire,
    round(lc.quantite * lc.prix_unitaire, 2) AS ligne_total,
    c.sous_total,
    c.tps,
    c.tvq,
    c.total
FROM commande c
JOIN client cl ON cl.id = c.client_id
JOIN ligne_commande lc ON lc.commande_id = c.id
JOIN produit p ON p.id = lc.produit_id;

-- 5.2 Revenus par client et par mois (agrégé)
CREATE OR REPLACE VIEW v_revenus_client_mois AS
SELECT
    cl.id AS client_id,
    cl.nom AS client_nom,
    date_trunc('month', c.date_commande::timestamp)::date AS mois,
    COUNT(DISTINCT c.id) AS nb_commandes,
    round(SUM(c.sous_total), 2) AS sous_total,
    round(SUM(c.tps), 2) AS tps,
    round(SUM(c.tvq), 2) AS tvq,
    round(SUM(c.total), 2) AS total
FROM commande c
JOIN client cl ON cl.id = c.client_id
WHERE c.statut = 'CONFIRMEE'
GROUP BY cl.id, cl.nom, date_trunc('month', c.date_commande::timestamp)::date;

-- 5.3 Top produits (quantités / CA / marge estimée)
CREATE OR REPLACE VIEW v_top_produits AS
SELECT
    p.id AS produit_id,
    p.sku,
    p.nom,
    p.categorie,
    SUM(lc.quantite) AS qte_vendue,
    round(SUM(lc.quantite * lc.prix_unitaire), 2) AS chiffre_affaires,
    round(SUM(lc.quantite * (lc.prix_unitaire - lc.cout_unitaire)), 2) AS marge_estimee
FROM ligne_commande lc
JOIN produit p ON p.id = lc.produit_id
JOIN commande c ON c.id = lc.commande_id
WHERE c.statut = 'CONFIRMEE'
GROUP BY p.id, p.sku, p.nom, p.categorie;

COMMIT;