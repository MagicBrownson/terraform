terraform {
  required_version = ">= 1.0"
  
  required_providers {
    http = {
      source  = "hashicorp/http"
      version = "~> 3.4"
    }
  }
}

# Variables
variable "pi_host" {
  description = "Raspberry Pi hostname or IP address"
  type        = string
  default     = "192.168.0.127"
}

variable "pi_user" {
  description = "SSH username for Raspberry Pi"
  type        = string
  default     = "matt"
}

variable "ssh_private_key_path" {
  description = "Path to SSH private key for authentication"
  type        = string
  default     = "~/.ssh/id_rsa"
}

variable "container_image" {
  description = "Docker image to deploy"
  type        = string
  default     = "nginx:alpine"
}

variable "container_name" {
  description = "Name for the Docker container"
  type        = string
  default     = "homelab-app"
}

variable "container_port" {
  description = "Port the container exposes"
  type        = number
  default     = 80
}

variable "host_port" {
  description = "Host port to bind the container to"
  type        = number
  default     = 8080
}

variable "health_check_path" {
  description = "HTTP path for health check"
  type        = string
  default     = "/"
}

variable "health_check_port" {
  description = "Port for health check"
  type        = number
  default     = 8080
}

variable "health_check_timeout" {
  description = "Health check timeout in seconds"
  type        = number
  default     = 5
}

variable "health_check_retries" {
  description = "Number of health check retries before rollback"
  type        = number
  default     = 3
}

variable "health_check_interval" {
  description = "Seconds between health check retries"
  type        = number
  default     = 2
}

# Local values for SSH connection
locals {
  ssh_connection = {
    type        = "ssh"
    user        = var.pi_user
    host        = var.pi_host
    private_key = file(pathexpand(var.ssh_private_key_path))
    timeout     = "30s"
  }
}

# Step 1: Stop and remove existing container (if any)
resource "null_resource" "cleanup_old_container" {
  triggers = {
    container_name = var.container_name
  }

  provisioner "remote-exec" {
    connection {
      type        = "ssh"
      user        = var.pi_user
      host        = var.pi_host
      private_key = file(pathexpand(var.ssh_private_key_path))
      timeout     = "30s"
    }

    inline = [
      "docker stop ${var.container_name} 2>/dev/null || true",
      "docker rm ${var.container_name} 2>/dev/null || true"
    ]
  }
}

# Step 2: Pull the Docker image
resource "null_resource" "pull_image" {
  depends_on = [null_resource.cleanup_old_container]

  triggers = {
    image = var.container_image
  }

  provisioner "remote-exec" {
    connection {
      type        = "ssh"
      user        = var.pi_user
      host        = var.pi_host
      private_key = file(pathexpand(var.ssh_private_key_path))
      timeout     = "30s"
    }

    inline = [
      "docker pull ${var.container_image}"
    ]
  }
}

# Step 3: Deploy the new container
resource "null_resource" "deploy_container" {
  depends_on = [null_resource.pull_image]

  triggers = {
    image       = var.container_image
    container_name = var.container_name
    host_port   = var.host_port
    container_port = var.container_port
  }

  provisioner "remote-exec" {
    connection {
      type        = "ssh"
      user        = var.pi_user
      host        = var.pi_host
      private_key = file(pathexpand(var.ssh_private_key_path))
      timeout     = "30s"
    }

    inline = [
      "docker run -d --name ${var.container_name} --restart unless-stopped -p ${var.host_port}:${var.container_port} ${var.container_image}"
    ]
  }
}

# Step 4: Wait for container to be ready
resource "null_resource" "wait_for_container" {
  depends_on = [null_resource.deploy_container]

  provisioner "remote-exec" {
    connection {
      type        = "ssh"
      user        = var.pi_user
      host        = var.pi_host
      private_key = file(pathexpand(var.ssh_private_key_path))
      timeout     = "30s"
    }

    inline = [
      "timeout 30 bash -c 'until docker exec ${var.container_name} echo \"Container ready\" > /dev/null 2>&1; do sleep 1; done'"
    ]
  }
}

# Step 5: Perform health check with retries and rollback
resource "null_resource" "health_check" {
  depends_on = [null_resource.wait_for_container]

  triggers = {
    container_id     = null_resource.deploy_container.id
    health_check_url = "http://${var.pi_host}:${var.health_check_port}${var.health_check_path}"
  }

  provisioner "local-exec" {
    command = <<-EOT
      RETRIES=${var.health_check_retries}
      INTERVAL=${var.health_check_interval}
      TIMEOUT=${var.health_check_timeout}
      HEALTH_URL="http://${var.pi_host}:${var.health_check_port}${var.health_check_path}"
      CONTAINER_NAME="${var.container_name}"
      SSH_KEY="${pathexpand(var.ssh_private_key_path)}"
      SSH_USER="${var.pi_user}"
      SSH_HOST="${var.pi_host}"
      
      echo "=========================================="
      echo "Starting health check for $CONTAINER_NAME"
      echo "Health check URL: $HEALTH_URL"
      echo "=========================================="
      
      HEALTH_CHECK_PASSED=false
      for i in $(seq 1 $RETRIES); do
        echo "[$i/$RETRIES] Performing health check..."
        if curl -f -s --max-time $TIMEOUT "$HEALTH_URL" > /dev/null 2>&1; then
          echo "✓ Health check PASSED on attempt $i"
          HEALTH_CHECK_PASSED=true
          break
        else
          echo "✗ Health check FAILED on attempt $i"
          if [ $i -lt $RETRIES ]; then
            echo "  Waiting $INTERVAL seconds before retry..."
            sleep $INTERVAL
          fi
        fi
      done
      
      if [ "$HEALTH_CHECK_PASSED" = "false" ]; then
        echo ""
        echo "=========================================="
        echo "✗ HEALTH CHECK FAILED after $RETRIES attempts"
        echo "Initiating automatic rollback..."
        echo "=========================================="
        
        # Rollback: stop and remove the failed container
        ssh -i "$SSH_KEY" \
            -o StrictHostKeyChecking=no \
            -o UserKnownHostsFile=/dev/null \
            -o ConnectTimeout=10 \
            "$SSH_USER@$SSH_HOST" \
            "docker stop $CONTAINER_NAME 2>/dev/null || true; docker rm $CONTAINER_NAME 2>/dev/null || true"
        
        echo "Rollback completed: container $CONTAINER_NAME has been removed"
        echo ""
        exit 1
      fi
      
      echo ""
      echo "=========================================="
      echo "✓ Deployment successful and healthy"
      echo "=========================================="
    EOT

    interpreter = ["bash", "-c"]
    
    on_failure = fail
  }
}

# Step 6: Post-deployment verification and status collection
resource "null_resource" "deployment_verification" {
  depends_on = [null_resource.health_check]

  triggers = {
    # Re-run verification if container changes
    container_id = null_resource.deploy_container.id
  }

  provisioner "local-exec" {
    command = <<-EOT
      CONTAINER_NAME="${var.container_name}"
      SSH_KEY="${pathexpand(var.ssh_private_key_path)}"
      SSH_USER="${var.pi_user}"
      SSH_HOST="${var.pi_host}"
      
      echo ""
      echo "=========================================="
      echo "Collecting deployment verification data..."
      echo "=========================================="
      
      # Get container status
      echo "Container Status:"
      ssh -i "$SSH_KEY" \
          -o StrictHostKeyChecking=no \
          -o UserKnownHostsFile=/dev/null \
          -o ConnectTimeout=10 \
          "$SSH_USER@$SSH_HOST" \
          "docker ps --filter name=^$CONTAINER_NAME$ --format '  ID: {{.ID}}\n  Image: {{.Image}}\n  Status: {{.Status}}\n  Ports: {{.Ports}}'" || echo "  Unable to retrieve status"
      
      echo ""
      echo "Container Resource Usage:"
      ssh -i "$SSH_KEY" \
          -o StrictHostKeyChecking=no \
          -o UserKnownHostsFile=/dev/null \
          -o ConnectTimeout=10 \
          "$SSH_USER@$SSH_HOST" \
          "docker stats $CONTAINER_NAME --no-stream --format '  CPU: {{.CPUPerc}}\n  Memory: {{.MemUsage}}\n  Network: {{.NetIO}}'" 2>/dev/null || echo "  Stats unavailable"
      
      echo ""
      echo "Recent Container Logs (last 10 lines):"
      ssh -i "$SSH_KEY" \
          -o StrictHostKeyChecking=no \
          -o UserKnownHostsFile=/dev/null \
          -o ConnectTimeout=10 \
          "$SSH_USER@$SSH_HOST" \
          "docker logs --tail 10 $CONTAINER_NAME" 2>/dev/null || echo "  Unable to retrieve logs"
      
      echo ""
      echo "=========================================="
      echo "Verification complete"
      echo "=========================================="
    EOT

    interpreter = ["bash", "-c"]
  }
}

# Outputs
output "deployment_status" {
  description = "Current deployment status"
  value = {
    container_name      = var.container_name
    container_image     = var.container_image
    host                = var.pi_host
    port                = var.host_port
    health_check_url    = "http://${var.pi_host}:${var.health_check_port}${var.health_check_path}"
    status              = "deployed"
    health_check_passed = true
    verified            = true
  }
  depends_on = [null_resource.deployment_verification]
}

output "container_info" {
  description = "Container information and access details"
  value = {
    name       = var.container_name
    image      = var.container_image
    access_url = "http://${var.pi_host}:${var.host_port}"
    ssh_access = "ssh ${var.pi_user}@${var.pi_host}"
    logs_cmd   = "ssh ${var.pi_user}@${var.pi_host} 'docker logs ${var.container_name}'"
    status_cmd = "ssh ${var.pi_user}@${var.pi_host} 'docker ps --filter name=^${var.container_name}$'"
  }
  depends_on = [null_resource.deployment_verification]
}

output "health_check_details" {
  description = "Health check configuration"
  value = {
    url      = "http://${var.pi_host}:${var.health_check_port}${var.health_check_path}"
    retries  = var.health_check_retries
    timeout  = "${var.health_check_timeout}s"
    interval = "${var.health_check_interval}s"
  }
  depends_on = [null_resource.deployment_verification]
}

