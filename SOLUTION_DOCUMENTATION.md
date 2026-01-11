# ActiveMQ Classic Kubernetes Deployment - Solution Documentation

## Overview
This document explains the complete solution for deploying ActiveMQ Classic 5.19.0 in Kubernetes with a fully functional web console and security authentication.

## Initial Problem

### Symptom
- Pod `activemq-0` in namespace `ks-new-activemq` was in **CrashLoopBackOff** status
- ActiveMQ broker failed to start due to configuration errors

### Root Cause
The `jetty.xml` configuration in the ConfigMap had an invalid property configuration that prevented Jetty from starting properly.

## Issues Encountered and Solutions

### Issue 1: Invalid Jetty Configuration - setAttribute Property

**Error Message:**
```
org.springframework.beans.NotWritablePropertyException: Invalid property 'setAttribute' of bean class [org.eclipse.jetty.webapp.WebAppContext]: Bean property 'setAttribute' is not writable
```

**Problem:**
In `02-configmap.yaml` (around line 149), the configuration attempted to use `setAttribute` as a Spring property:
```xml
<property name="setAttribute">
    <map>
        <entry key="org.apache.tomcat.InstanceManager" value-ref="jspInstanceManager" />
    </map>
</property>
```

This is not a valid Spring Bean property for WebAppContext. The `setAttribute()` method is not a setter but requires programmatic invocation.

**Solution:**
Initially attempted to use `attributes` property, but this also failed due to type conversion issues. The final solution was to remove JSP-specific configuration and use ActiveMQ's built-in `JspConfigurer` class.

---

### Issue 2: JSP Support Configuration

**Error Message:**
```
org.apache.jasper.JasperException: /index.jsp (line: [18], column: [0]) null
```

**Problem:**
The admin console JSP pages couldn't be compiled because the JSP InstanceManager wasn't properly configured for the Jetty WebAppContext.

**Solution:**
Used ActiveMQ's `JspConfigurer.configureJetty` method which properly initializes JSP support:

```xml
<bean id="configureJetty" class="org.springframework.beans.factory.config.MethodInvokingFactoryBean">
    <property name="staticMethod" value="org.apache.activemq.web.config.JspConfigurer.configureJetty" />
    <property name="arguments">
        <list>
            <ref bean="Server" />
            <ref bean="secHandlerCollection" />
        </list>
    </property>
</bean>

<bean id="invokeStart" class="org.springframework.beans.factory.config.MethodInvokingFactoryBean" depends-on="configureJetty">
    <property name="targetObject" ref="Server" />
    <property name="targetMethod" value="start" />
</bean>
```

This ensures JSP support is configured before the server starts.

---

### Issue 3: Tomcat Library Version Conflicts

**Error Message:**
```
java.lang.AbstractMethodError: Receiver class org.apache.tomcat.util.descriptor.tld.TldRuleSet does not define or inherit an implementation of the resolved method 'abstract java.lang.String getNamespaceURI()'
```

**Problem:**
The ActiveMQ Classic 5.19.0 Docker image contained conflicting Tomcat libraries:
- `apache-jsp-8.5.100.jar` (Tomcat 8.5)
- `apache-el-8.5.100.jar` (Tomcat 8.5)
- `ecj-3.17.0.jar` (older Eclipse Java Compiler)
- `tomcat-servlet-api-9.0.100.jar` (Tomcat 9.0)

The custom image added `tomcat-embed-jasper-9.0.89.jar` but this didn't match the servlet API version (9.0.100).

**Solution:**
Created a custom Docker image that:
1. Removes conflicting Tomcat 8.5 libraries
2. Adds complete Tomcat 9.0.100 embed dependencies with matching versions

---

### Issue 4: Missing tomcat-juli Dependency

**Error Message:**
```
java.lang.NoClassDefFoundError: org/apache/juli/logging/LogFactory
```

**Problem:**
`tomcat-embed-jasper` requires `tomcat-juli` logging classes which are included in `tomcat-embed-core`.

**Solution:**
Added `tomcat-embed-core-9.0.100.jar` to the Docker image.

---

### Issue 5: Security Not Enforcing Authentication

**Problem:**
Web console was accessible without authentication. No login prompt appeared.

**Root Cause:**
The security constraints were defined but not applied to the handler chain. The `ConstraintSecurityHandler` was missing.

**Solution:**
Added `ConstraintSecurityHandler` to wrap the application handlers with security:

```xml
<bean id="securityHandler" class="org.eclipse.jetty.security.ConstraintSecurityHandler">
    <property name="loginService" ref="securityLoginService" />
    <property name="authenticator">
        <bean class="org.eclipse.jetty.security.authentication.BasicAuthenticator" />
    </property>
    <property name="constraintMappings">
        <list>
            <ref bean="adminSecurityConstraintMapping" />
            <ref bean="securityConstraintMapping" />
        </list>
    </property>
    <property name="handler" ref="secHandlerCollection" />
</bean>
```

Changed the Server handler to use `securityHandler` instead of directly referencing `secHandlerCollection`.

---

## Final Docker Image Configuration

### Dockerfile (Final Version)
```dockerfile
FROM apache/activemq-classic:5.19.0

# Remove old Tomcat 8.5 and outdated libraries that conflict
RUN rm -f /opt/apache-activemq/lib/web/apache-jsp-8.5.100.jar \
    /opt/apache-activemq/lib/web/apache-el-8.5.100.jar \
    /opt/apache-activemq/lib/web/ecj-3.17.0.jar

# Add Tomcat 9.0.100 embed libraries with all dependencies
ADD tomcat-embed-core-9.0.100.jar /opt/apache-activemq/lib/
ADD tomcat-embed-jasper-9.0.100.jar /opt/apache-activemq/lib/
ADD tomcat-embed-el-9.0.100.jar /opt/apache-activemq/lib/
ADD ecj-3.26.0.jar /opt/apache-activemq/lib/web/
```

### Required JAR Files
Download from Maven Central:

1. **tomcat-embed-core-9.0.100.jar** (3.5 MB)
   - URL: https://repo1.maven.org/maven2/org/apache/tomcat/embed/tomcat-embed-core/9.0.100/tomcat-embed-core-9.0.100.jar
   - Contains: Tomcat core classes including tomcat-juli logging

2. **tomcat-embed-jasper-9.0.100.jar** (653 KB)
   - URL: https://repo1.maven.org/maven2/org/apache/tomcat/embed/tomcat-embed-jasper/9.0.100/tomcat-embed-jasper-9.0.100.jar
   - Contains: JSP compiler and runtime

3. **tomcat-embed-el-9.0.100.jar** (258 KB)
   - URL: https://repo1.maven.org/maven2/org/apache/tomcat/embed/tomcat-embed-el/9.0.100/tomcat-embed-el-9.0.100.jar
   - Contains: Expression Language implementation

4. **ecj-3.26.0.jar** (3.0 MB)
   - URL: https://repo1.maven.org/maven2/org/eclipse/jdt/ecj/3.26.0/ecj-3.26.0.jar
   - Contains: Eclipse Java Compiler for JSP compilation

### Image Versions Created
- **v3**: Initial attempt with tomcat-embed-jasper-9.0.89.jar (failed - version mismatch)
- **v4**: Updated to tomcat-embed-jasper-9.0.100.jar (failed - missing dependencies)
- **v5**: Added tomcat-embed-el-9.0.100.jar (failed - still missing tomcat-juli)
- **v6**: Complete solution with all dependencies ✅ **WORKING**

---

## ConfigMap Configuration

### Key Changes in jetty.xml

#### 1. Security Handler (Lines 165-177)
```xml
<bean id="securityHandler" class="org.eclipse.jetty.security.ConstraintSecurityHandler">
    <property name="loginService" ref="securityLoginService" />
    <property name="authenticator">
        <bean class="org.eclipse.jetty.security.authentication.BasicAuthenticator" />
    </property>
    <property name="constraintMappings">
        <list>
            <ref bean="adminSecurityConstraintMapping" />
            <ref bean="securityConstraintMapping" />
        </list>
    </property>
    <property name="handler" ref="secHandlerCollection" />
</bean>
```

This wraps all web handlers with HTTP Basic Authentication using the ActiveMQRealm.

#### 2. JSP Configuration (Lines 202-208)
```xml
<bean id="configureJetty" class="org.springframework.beans.factory.config.MethodInvokingFactoryBean">
    <property name="staticMethod" value="org.apache.activemq.web.config.JspConfigurer.configureJetty" />
    <property name="arguments">
        <list>
            <ref bean="Server" />
            <ref bean="secHandlerCollection" />
        </list>
    </property>
</bean>

<bean id="invokeStart" class="org.springframework.beans.factory.config.MethodInvokingFactoryBean" depends-on="configureJetty">
    <property name="targetObject" ref="Server" />
    <property name="targetMethod" value="start" />
</bean>
```

This uses ActiveMQ's built-in JSP configurer to properly set up the JSP runtime environment.

#### 3. Server Handler Configuration (Lines 190-199)
```xml
<property name="handler">
    <bean id="handlers" class="org.eclipse.jetty.server.handler.HandlerCollection">
        <property name="handlers">
            <list>
                <ref bean="securityHandler" />
                <ref bean="defaultHandler" />
            </list>
        </property>
    </bean>
</property>
```

Changed from directly using `secHandlerCollection` to using `securityHandler` which wraps it with authentication.

---

## Deployment Process

### Step-by-Step Deployment

1. **Build Docker Image**
   ```bash
   docker build -t kadirsahan/active-custom-v6:5.19.0 .
   docker push kadirsahan/active-custom-v6:5.19.0
   ```

2. **Apply Kubernetes Manifests**
   ```bash
   kubectl apply -f 01-namespace.yaml
   kubectl apply -f 02-configmap.yaml
   kubectl apply -f 03-statefulset.yaml
   kubectl apply -f 04-service.yaml
   ```

3. **Verify Deployment**
   ```bash
   kubectl get pods -n ks-new-activemq
   kubectl logs activemq-0 -n ks-new-activemq
   ```

4. **Test Authentication**
   ```bash
   # Should return 401 Unauthorized
   curl -I http://192.168.58.100:8161/admin/

   # Should return 200 OK
   curl -I -u admin:admin http://192.168.58.100:8161/admin/
   ```

---

## Final Working Configuration

### Pod Status
```
NAME         READY   STATUS    RESTARTS   AGE
activemq-0   1/1     Running   0          3m
```

### Service Endpoints
```
NAME          TYPE           EXTERNAL-IP      PORT(S)
activemq-lb   LoadBalancer   192.168.58.100   61616:32346/TCP,5672:31343/TCP,61613:30650/TCP,1883:32293/TCP,61614:32092/TCP,8161:32004/TCP
```

### Access Information
- **Web Console**: http://192.168.58.100:8161/admin/
- **Authentication**: HTTP Basic Auth with realm "ActiveMQRealm"
- **Credentials**:
  - Admin: `admin` / `admin`
  - User: `user` / `user`
- **OpenWire**: 192.168.58.100:61616
- **AMQP**: 192.168.58.100:5672
- **STOMP**: 192.168.58.100:61613
- **MQTT**: 192.168.58.100:1883
- **WebSocket**: 192.168.58.100:61614

### Test Results
```bash
# Without credentials
$ curl -s -o /dev/null -w "%{http_code}" http://192.168.58.100:8161/admin/
401

# With credentials
$ curl -s -o /dev/null -w "%{http_code}" -u admin:admin http://192.168.58.100:8161/admin/
200
```

---

## Technical Architecture

### Component Stack
```
┌─────────────────────────────────────────────────────┐
│ Browser / Client                                     │
└─────────────────────┬───────────────────────────────┘
                      │ HTTP Basic Auth
┌─────────────────────▼───────────────────────────────┐
│ LoadBalancer Service (192.168.58.100:8161)          │
└─────────────────────┬───────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────┐
│ Jetty Server (ConstraintSecurityHandler)            │
│  ├─ BasicAuthenticator                              │
│  ├─ HashLoginService (jetty-realm.properties)       │
│  └─ Security Constraints                            │
└─────────────────────┬───────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────┐
│ Handler Collection                                   │
│  ├─ RewriteHandler (X-FRAME-OPTIONS)                │
│  ├─ WebAppContext (/admin) + JSP Support            │
│  ├─ WebAppContext (/api)                            │
│  └─ ResourceHandler (/)                             │
└─────────────────────┬───────────────────────────────┘
                      │
┌─────────────────────▼───────────────────────────────┐
│ ActiveMQ Broker 5.19.0                              │
│  ├─ KahaDB Persistence                              │
│  ├─ Transport Connectors (OpenWire, AMQP, etc.)    │
│  └─ Destinations (8 queues configured)              │
└─────────────────────────────────────────────────────┘
```

### Library Dependencies
```
ActiveMQ Webapps
    ├─ tomcat-embed-core-9.0.100.jar
    │   └─ org.apache.juli.logging.LogFactory
    ├─ tomcat-embed-jasper-9.0.100.jar
    │   ├─ JSP Compiler
    │   └─ JSP Runtime
    ├─ tomcat-embed-el-9.0.100.jar
    │   └─ Expression Language
    ├─ ecj-3.26.0.jar
    │   └─ Java Compiler
    ├─ tomcat-servlet-api-9.0.100.jar
    └─ jetty-*.jar (9.4.57.v20241219)
        ├─ jetty-server
        ├─ jetty-webapp
        ├─ jetty-security
        └─ apache-jsp-9.4.57.v20241219.jar
```

---

## Troubleshooting Guide

### Pod in CrashLoopBackOff
1. Check logs: `kubectl logs activemq-0 -n ks-new-activemq`
2. Look for Spring/Jetty configuration errors
3. Verify ConfigMap is correctly mounted
4. Check for library version conflicts

### Web Console Returns 500 Error
1. Check for JSP compilation errors in logs
2. Verify tomcat-embed-jasper dependencies are present
3. Ensure JspConfigurer is being invoked
4. Check file permissions in webapps directory

### No Authentication Prompt
1. Verify ConstraintSecurityHandler is configured
2. Check security constraint mappings
3. Ensure BasicAuthenticator is set
4. Verify jetty-realm.properties is mounted correctly

### Authentication Fails
1. Check jetty-realm.properties syntax: `username: password, role`
2. Verify realm name matches: "ActiveMQRealm"
3. Check constraint roles match user roles
4. Test with curl: `curl -v -u admin:admin http://...`

---

## Lessons Learned

1. **Version Compatibility is Critical**: All Tomcat embed libraries must use the same version (9.0.100)
2. **Security Handlers Must Be Explicit**: Spring XML configuration requires explicit ConstraintSecurityHandler setup
3. **JSP Support Needs Special Configuration**: Use ActiveMQ's JspConfigurer rather than manual setup
4. **Remove Conflicting Libraries**: Old Tomcat 8.5 jars must be removed from the base image
5. **Dependencies Matter**: tomcat-embed-core is required for tomcat-juli logging

---

## Future Improvements

1. **HTTPS Support**: Add SSL/TLS configuration for secure web console access
2. **LDAP Authentication**: Replace file-based authentication with LDAP/AD
3. **Monitoring**: Add Prometheus metrics and Grafana dashboards
4. **High Availability**: Deploy multiple broker instances with network of brokers
5. **Resource Limits**: Fine-tune CPU/memory limits based on actual usage
6. **Backup Strategy**: Implement automated backup for KahaDB persistence data

---

## References

- ActiveMQ Classic Documentation: https://activemq.apache.org/components/classic/
- Jetty Security Guide: https://eclipse.dev/jetty/documentation/
- Tomcat Embed Libraries: https://tomcat.apache.org/tomcat-9.0-doc/
- Kubernetes StatefulSet: https://kubernetes.io/docs/concepts/workloads/controllers/statefulset/

---

**Document Version**: 1.0
**Last Updated**: 2026-01-11
**ActiveMQ Version**: 5.19.0
**Working Image**: kadirsahan/active-custom-v6:5.19.0
