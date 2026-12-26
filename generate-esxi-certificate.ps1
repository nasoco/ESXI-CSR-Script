
<#
.SYNOPSIS
    Automates certificate generation, enrollment, and
    deployment for VMware ESXi hosts.

.DESCRIPTION
    Generates a Certificate Signing Request (CSR) and private
    key directly on an ESXi host, submits the CSR to an enterprise
    Certificate Authority, and replaces the existing self-signed
    certificate with a CA-issued certificate.

.NOTES
    Organization-specific information has been sanitized
    for public documentation purposes.
    All infrastructure identifiers are fictional.
#>

$host_name = Read-Host -Prompt "Enter Name of ESXi Host: "
$ip_address = Read-Host -Prompt "Enter IP Address of ESXi Host: "
Write-Host $ip_address

<#
Create an OpenSSL configuration file based on user input.

The CSR and private key are generated directly on the ESXi
host because the enterprise certificate template does not
permit private key export.
#>

$cnf_file = @"
[ req ]
default_bits       = 2048
distinguished_name = req_distinguished_name
req_extensions     = v3_req
prompt             = no
default_md         = sha256

[ req_distinguished_name ]
C  = US
ST = STATE
L  = CITY
O  = Example Corporation
OU = Information Technology
CN = $host_name.example.com
emailAddress = sysadmin@example.com

[ v3_req ]
# Extended Key Usage
extendedKeyUsage = serverAuth

# Subject Alternative Names
subjectAltName = @alt_names

[ alt_names ]
DNS.1 = $host_name.example.com
DNS.2 = $host_name
IP.1  = $ip_address
"@

# Retrieve current user
$user = $env:USERNAME

# Create local working directory
mkdir "C:\Users\$user\Downloads\${host_name}_cert"
$new_dir = "${host_name}_cert"
cd C:\Users\$user\Downloads\$new_dir

# Define local file path
$FilePath = "C:\Users\$user\Downloads\$new_dir"

# Format configuration file for the ESXi host
$cnf_file -replace "`r`n", "`n" |
    Set-Content -Path "$FilePath\$host_name.cnf" -Encoding ascii

$config_file = "$FilePath\$host_name.cnf"

Write-Host "Config file created: $host_name.cnf"

# Copy configuration file to ESXi host
scp $config_file root@${host_name}:/etc/vmware/ssl

Write-Host "Copied $config_file to $host_name"

$csr_file = "$host_name.csr"

# Generate CSR and private key using OpenSSL
$openssl_cmd = "cd /etc/vmware/ssl && openssl req -new -nodes -out $csr_file -keyout $host_name.key -config $host_name.cnf"

ssh -tt "root@$host_name" "$openssl_cmd"

Write-Host "CSR and private key generated on host"

# Retrieve generated CSR to local machine
scp root@${host_name}:/etc/vmware/ssl/$csr_file "$FilePath"

Write-Host "Retrieved $csr_file to $FilePath"

# Submit CSR to enterprise Certificate Authority
certreq -submit -attrib "CertificateTemplate:CustomWebServer" `
    -config "ca01.example.com\Example Enterprise CA" `
    "$host_name.csr" "$host_name.cer"

Write-Host "Submitted CSR request"

# Enter request ID after certificate approval
Write-Host "Enter request ID once the certificate has been approved"

$request_id = Read-Host -Prompt "Enter the Request ID: "

# Retrieve approved certificate
certreq -retrieve $request_id "$FilePath\$host_name.cer"

# Transfer certificate to ESXi host
scp "$FilePath\$host_name.cer" root@${host_name}:/etc/vmware/ssl

Write-Host "$host_name.cer moved to host"

# Normalize certificate file line endings
$format_cer_cmd = "sed -i 's/\r//g' /etc/vmware/ssl/$host_name.cer"

ssh -tt "root@$host_name" "$format_cer_cmd"

# Shell script for replacing ESXi self-signed certificates
$rui_edit = @"
#!/bin/sh
cd /etc/vmware/ssl || { echo '/etc/vmware/ssl not found!'; exit 1; }

# Verify replacement files exist before modifying certificates
if [ ! -f ${host_name}.key ] || [ ! -f ${host_name}.cer ]; then
    echo "New key/cert files not found"
    exit 1
fi

# Backup existing certificate and private key
[ -f rui.key ] && cp rui.key rui.key.bak
[ -f rui.crt ] && cp rui.crt rui.crt.bak

# Replace existing certificate and private key
mv ${host_name}.key rui.key
mv ${host_name}.cer rui.crt

echo "Certificate replacement complete"
"@

# Write shell script with LF endings and no BOM
$scriptFile = "$FilePath\rui_edit.sh"

$rui_edit -replace "`r`n", "`n" |
    Out-File -FilePath $scriptFile -Encoding utf8NoBOM

# Transfer shell script to ESXi host
scp $scriptFile root@${host_name}:/tmp/rui_edit.sh

# Make script executable and execute it
ssh root@$host_name "sed -i 's/\r$//' /tmp/rui_edit.sh; chmod +x /tmp/rui_edit.sh; /tmp/rui_edit.sh"

Write-Host "Script execution complete"

# Recovery command to regenerate self-signed certificates
# /sbin/generate-certificates
