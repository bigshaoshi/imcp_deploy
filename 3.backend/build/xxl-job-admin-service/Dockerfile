FROM eclipse-temurin:17-jre-jammy

RUN sed -i 's/, TLSv1\(.1\)\{0,1\}//g' /opt/java/openjdk/conf/security/java.security

WORKDIR /app

ENV TZ=Asia/Shanghai \
    JAVA_TOOL_OPTIONS="-XX:+UseContainerSupport \
-XX:MaxRAMPercentage=70 \
-XX:+UseG1GC \
-XX:+ExitOnOutOfMemoryError \
-XX:+HeapDumpOnOutOfMemoryError"

# 创建用户
RUN addgroup --gid 1001 spring && \
    adduser --uid 1001 --ingroup spring --disabled-password spring && \
    mkdir /app/config

# 拷贝应用
COPY target/*.jar /app/app.jar
COPY config/application-sqlserver.yml /app/config/application-sqlserver.yml

# 权限
RUN chown -R spring:spring /app

USER spring

EXPOSE 9969

ENTRYPOINT ["java","-jar","/app/app.jar"]