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
