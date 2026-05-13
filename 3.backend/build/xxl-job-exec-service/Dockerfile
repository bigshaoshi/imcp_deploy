FROM eclipse-temurin:17-jre-jammy

RUN sed -i 's/, TLSv1\(.1\)\{0,1\}//g' /opt/java/openjdk/conf/security/java.security

WORKDIR /app

ENV TZ=Asia/Shanghai \
    SPRING_PROFILES_ACTIVE=prod \
    JAVA_OPTS="-XX:+UseContainerSupport -XX:MaxRAMPercentage=75 -XX:+UseG1GC" \
    NACOS_ADDRESS="nacos-server:8848"

# 创建用户
RUN addgroup --gid 1001 spring && \
    adduser --uid 1001 --ingroup spring --disabled-password spring && \
    mkdir /app/config

# 拷贝应用
COPY target/*.jar /app/app.jar
COPY config/application-prod.properties /app/config/application-prod.properties

# 权限
RUN chown -R spring:spring /app

USER spring

EXPOSE 9989
EXPOSE 9999

ENTRYPOINT ["sh", "-c", "java $JAVA_OPTS -jar /app/app.jar"]