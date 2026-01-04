# Raspberry Pi Homelab - Terraform Infrastructure

This Terraform configuration manages Docker container deployments on a Raspberry Pi homelab using SSH-based provisioning.

## Features

- **SSH-based Deployment**: All provisioning happens over SSH, no agents required
- **Docker Container Management**: Deploys and manages containers on the Raspberry Pi
- **HTTP Health Checks**: Validates container health via HTTP endpoints with configurable retries
- **Automatic Rollback**: Failed health checks trigger automatic container removal
- **Post-Deployment Verification**: Collects container status, resource usage, and recent logs
- **Idempotent Operations**: Safe to run multiple times
- **Clear Status Outputs**: Deployment status is clearly reported with helpful commands

## Prerequisites

1. **Terraform** >= 1.0 installed
2. **SSH Access** to the Raspberry Pi:
   - SSH key pair configured
   - Key-based authentication working
   - User has Docker permissions (typically via `docker` group)
3. **Network Access** to the Raspberry Pi from your Terraform execution machine

## Configuration

### Default Settings

- **Raspberry Pi**: `192.168.0.127`
- **SSH User**: `matt`
- **Container**: `nginx:alpine` on port `8080`
- **Health Check**: HTTP GET to `http://192.168.0.127:8080/`

### Customization

1. Copy `terraform.tfvars.example` to `terraform.tfvars`:
   ```bash
   cp terraform.tfvars.example terraform.tfvars
   ```

2. Edit `terraform.tfvars` with your settings:
   ```hcl
   pi_host              = "192.168.0.127"
   pi_user              = "matt"
   ssh_private_key_path = "~/.ssh/id_rsa"
   
   container_image      = "nginx:alpine"
   container_name       = "homelab-app"
   host_port            = 8080
   ```

## Usage

### Initial Setup

```bash
# Initialize Terraform
terraform init

# Review the deployment plan
terraform plan

# Apply the configuration
terraform apply
```

### Verify Deployment

After successful deployment, Terraform will output:
- Deployment status
- Container information
- Health check URL

Access your application at the URL shown in the outputs (e.g., `http://192.168.0.127:8080`).

### Update Deployment

To update the container image or configuration:

```bash
# Modify variables or main.tf
terraform plan
terraform apply
```

Terraform will:
1. Stop and remove the old container
2. Pull the new image
3. Deploy the new container
4. Run health checks
5. Rollback automatically if health checks fail

### Destroy

To remove the deployment:

```bash
terraform destroy
```

## How It Works

### Deployment Flow

1. **Cleanup**: Stops and removes any existing container with the same name
2. **Image Pull**: Pulls the specified Docker image
3. **Container Deploy**: Creates and starts the new container
4. **Wait**: Waits for container to be ready
5. **Health Check**: Performs HTTP health checks with retries
6. **Rollback**: If health checks fail, automatically removes the container
7. **Verification**: Collects container status, resource usage, and recent logs for observability

### Health Check Mechanism

- Performs HTTP GET requests to the configured health check URL
- Retries up to `health_check_retries` times (default: 3)
- Waits `health_check_interval` seconds between retries (default: 2)
- Uses `health_check_timeout` seconds per request (default: 5)
- On failure, automatically stops and removes the container

### Idempotency

- Uses `null_resource` with triggers to detect changes
- Only redeploys when image, ports, or container name changes
- Safe to run `terraform apply` multiple times

## Troubleshooting

### SSH Connection Issues

```bash
# Test SSH connection manually
ssh -i ~/.ssh/id_rsa matt@192.168.0.127
```

### Docker Permission Issues

Ensure the SSH user is in the `docker` group:
```bash
sudo usermod -aG docker matt
```

### Health Check Failures

1. Verify the container is running:
   ```bash
   ssh matt@192.168.0.127 "docker ps"
   ```

2. Test the health check URL manually:
   ```bash
   curl http://192.168.0.127:8080/
   ```

3. Check container logs:
   ```bash
   ssh matt@192.168.0.127 "docker logs homelab-app"
   ```

## Security Considerations

- SSH keys should have appropriate permissions (`chmod 600`)
- Consider using SSH agent forwarding for key management
- Health checks are performed from the Terraform execution machine
- Containers run with default Docker security settings

## Recent Improvements

### Observability Enhancement (Current)
- Added post-deployment verification step
- Collects container status, resource usage, and recent logs
- Provides helpful commands in outputs for manual inspection
- Improves debugging and operational clarity

## Future Improvements

Potential enhancements (in priority order):
- Reliability: Enhanced retry logic, exponential backoff, graceful shutdown
- Observability: Log aggregation, metrics collection, centralized logging
- Security: SSH key rotation, container security hardening, least privilege
- Maintainability: Module structure, reusable components, configuration validation
- Automation: GitOps integration, CI/CD pipelines, automated testing

