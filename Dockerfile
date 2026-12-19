FROM maven:3.9-eclipse-temurin-21 AS build

WORKDIR /app

COPY pom.xml .
RUN mvn -B -ntp dependency:go-offline

COPY src ./src
RUN mvn -B -ntp clean verify

FROM eclipse-temurin:21-jre

WORKDIR /app

COPY --from=build /app/target/tesla-tracking.jar app.jar

EXPOSE 8081

ENTRYPOINT ["java", "-jar", "app.jar"]
