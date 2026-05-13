FROM eclipse-temurin:17-jre-jammy

RUN sed -i 's/, TLSv1\(.1\)\{0,1\}//g' /opt/java/openjdk/conf/security/java.security

WORKDIR /app

# ==== 通用环境 ====
ENV TZ=Asia/Shanghai \
    JAVA_TOOL_OPTIONS="-XX:+UseContainerSupport \
-XX:MaxRAMPercentage=70 \
-XX:+UseG1GC \
-XX:+ExitOnOutOfMemoryError \
-XX:+HeapDumpOnOutOfMemoryError"

# ==== 时区修正 ====
RUN ln -sf /usr/share/zoneinfo/$TZ /etc/localtime && echo $TZ > /etc/timezone

# 创建用户
RUN addgroup --gid 1001 spring && \
    adduser --uid 1001 --ingroup spring --disabled-password spring

# 拷贝应用
COPY target/imcp-system-biz.jar /app/app.jar

# 权限
RUN mkdir -p /app/logs/system-service && \
    chown -R spring:spring /app

USER spring

EXPOSE 8082

ENTRYPOINT ["java","-jar","/app/app.jar"]