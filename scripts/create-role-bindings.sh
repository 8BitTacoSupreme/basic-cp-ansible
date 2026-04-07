#!/usr/bin/env bash
set -euo pipefail

# Post-deployment RBAC role binding setup for Confluent Platform 8.1.0
# Requires: confluent CLI installed, MDS running and reachable.
#
# Usage: ./create-role-bindings.sh
#
# This script must run AFTER the platform is deployed because MDS
# must be healthy before role bindings can be created.

# -----------------------------------------------------------
# Configuration — update these for your environment
# -----------------------------------------------------------
MDS_URL="https://broker01:8090"
KAFKA_CLUSTER_ID="REPLACE_ME_CLUSTER_ID"   # Get via: confluent cluster describe
SR_CLUSTER_ID="schema-registry"
CONNECT_CLUSTER_ID="connect-cluster"
KSQL_CLUSTER_ID="ksql-cluster"

MDS_USER="mds"
MDS_PASSWORD="REPLACE_ME"

CA_CERT="/home/kafka_admin/certs/ca.crt"

# -----------------------------------------------------------
# Login to MDS
# -----------------------------------------------------------
echo "Logging in to MDS at $MDS_URL..."
confluent login \
    --url "$MDS_URL" \
    --ca-cert-path "$CA_CERT" \
    --save

echo "Login successful."
echo ""

# -----------------------------------------------------------
# Helper function
# -----------------------------------------------------------
create_binding() {
    local principal="$1"
    local role="$2"
    shift 2
    echo "  Creating: $principal -> $role $*"
    confluent iam rbac role-binding create \
        --principal "User:$principal" \
        --role "$role" \
        "$@" \
        --force
}

# -----------------------------------------------------------
# Schema Registry role bindings
# -----------------------------------------------------------
echo "Setting up Schema Registry role bindings..."
create_binding schema_registry SecurityAdmin \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --schema-registry-cluster "$SR_CLUSTER_ID"

create_binding schema_registry ResourceOwner \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:_schemas"

create_binding schema_registry DeveloperRead \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:_confluent-license"

create_binding schema_registry DeveloperWrite \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:_confluent-license"

create_binding schema_registry ResourceOwner \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Group:schema-registry"

echo ""

# -----------------------------------------------------------
# Kafka Connect role bindings
# -----------------------------------------------------------
echo "Setting up Kafka Connect role bindings..."
create_binding connect_worker SecurityAdmin \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --connect-cluster "$CONNECT_CLUSTER_ID"

create_binding connect_worker ResourceOwner \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:connect-configs"

create_binding connect_worker ResourceOwner \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:connect-offsets"

create_binding connect_worker ResourceOwner \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:connect-status"

create_binding connect_worker ResourceOwner \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Group:connect-cluster"

create_binding connect_worker DeveloperRead \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:_confluent-license"

create_binding connect_worker DeveloperWrite \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:_confluent-license"

echo ""

# -----------------------------------------------------------
# ksqlDB role bindings
# -----------------------------------------------------------
echo "Setting up ksqlDB role bindings..."
create_binding ksql SecurityAdmin \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --ksql-cluster "$KSQL_CLUSTER_ID"

create_binding ksql ResourceOwner \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:_confluent-ksql-ksql-cluster"  --prefix

create_binding ksql ResourceOwner \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:ksql-processing-log"

create_binding ksql DeveloperRead \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:_confluent-license"

create_binding ksql DeveloperWrite \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:_confluent-license"

echo ""

# -----------------------------------------------------------
# REST Proxy role bindings
# -----------------------------------------------------------
echo "Setting up REST Proxy role bindings..."
create_binding rest_proxy DeveloperRead \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:_confluent-license"

create_binding rest_proxy DeveloperWrite \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:_confluent-license"

echo ""

# -----------------------------------------------------------
# Control Center Next-Gen role bindings
# -----------------------------------------------------------
echo "Setting up Control Center Next-Gen role bindings..."
create_binding control_center SystemAdmin \
    --kafka-cluster "$KAFKA_CLUSTER_ID"

create_binding control_center DeveloperRead \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:_confluent-license"

create_binding control_center DeveloperWrite \
    --kafka-cluster "$KAFKA_CLUSTER_ID" \
    --resource "Topic:_confluent-license"

echo ""

# -----------------------------------------------------------
# Summary
# -----------------------------------------------------------
echo "=============================="
echo "Role bindings created successfully."
echo "=============================="
echo ""
echo "Verify with:"
echo "  confluent iam rbac role-binding list --kafka-cluster $KAFKA_CLUSTER_ID --principal User:schema_registry"
echo "  confluent iam rbac role-binding list --kafka-cluster $KAFKA_CLUSTER_ID --principal User:connect_worker"
echo "  confluent iam rbac role-binding list --kafka-cluster $KAFKA_CLUSTER_ID --principal User:ksql"
echo "  confluent iam rbac role-binding list --kafka-cluster $KAFKA_CLUSTER_ID --principal User:rest_proxy"
echo "  confluent iam rbac role-binding list --kafka-cluster $KAFKA_CLUSTER_ID --principal User:control_center"
