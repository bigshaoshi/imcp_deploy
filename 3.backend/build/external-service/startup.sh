#!/bin/sh
exec java -Xms${XMS_OPTS} -Xmx${XMX_OPTS} \
  -Djava.security.egd=file:/dev/./urandom \
  -jar app.jar \
  --spring.profiles.active=${SPRING_PROFILES_ACTIVE} \
  --spring.cloud.nacos.discovery.server-addr=${NACOS_ADDRESS} \
