#!/bin/bash

echo "Génération de trafic..."

for i in {1..50}
do
  curl -s http://localhost:3000/users > /dev/null
  curl -s http://localhost:3000/users/1 > /dev/null
  curl -s http://localhost:3001/products > /dev/null
  curl -s http://localhost:3001/products/1 > /dev/null
  echo "Requête $i envoyée"
  sleep 0.5
done

echo "Terminé !"