# syntax=docker/dockerfile:1
# 같은 Dockerfile로 was / mock (나중에 gateway) 이미지를 만든다:  --build-arg MODULE=was
# PC에 Gradle이 없어도 됨 (컨테이너 안에서 빌드). 의존성은 캐시에 남아 두 번째부터 빠름.
FROM gradle:8.14-jdk17 AS build
WORKDIR /src
COPY . .
ARG MODULE
RUN --mount=type=cache,target=/home/gradle/.gradle,sharing=locked \
    gradle :${MODULE}:bootJar --no-daemon -x test -q

FROM eclipse-temurin:17-jre
ARG MODULE
COPY --from=build /src/${MODULE}/build/libs/${MODULE}.jar /app/app.jar
EXPOSE 8080
ENTRYPOINT ["java", "-jar", "/app/app.jar"]
