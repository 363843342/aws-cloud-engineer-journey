resource "aws_security_group" "alb" {
  name   = "property-alb-sg"
  vpc_id = module.vpc.vpc_id

  ingress {
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_security_group" "ecs" {
  name   = "property-ecs-sg"
  vpc_id = module.vpc.vpc_id

  ingress {
    from_port       = 8080
    to_port         = 8080
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_lb" "main" {
  name               = "property-api-alb"
  load_balancer_type = "application"
  subnets            = module.vpc.public_subnets
  security_groups    = [aws_security_group.alb.id]
}

resource "aws_lb_target_group" "blue" {
  name        = "property-tg-blue"
  port        = 8080
  protocol    = "HTTP"
  vpc_id      = module.vpc.vpc_id
  target_type = "ip"

  health_check {
    path                = "/health"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

resource "aws_lb_target_group" "green" {
  name        = "property-tg-green"
  port        = 8080
  protocol    = "HTTP"
  vpc_id      = module.vpc.vpc_id
  target_type = "ip"

  health_check {
    path                = "/health"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }
}

# production port 80：Based on active_color, Cutover
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = var.active_color == "blue" ? aws_lb_target_group.blue.arn : aws_lb_target_group.green.arn
  }
}

# Preview Port 8080：Always pointing to non-active environments for Cutover validation
resource "aws_lb_listener" "preview" {
  load_balancer_arn = aws_lb.main.arn
  port              = 8080
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = var.active_color == "blue" ? aws_lb_target_group.green.arn : aws_lb_target_group.blue.arn
  }
}

resource "aws_cloudwatch_log_group" "ecs" {
  name              = "/ecs/property-api"
  retention_in_days = 7
}

resource "aws_ecs_cluster" "training" {
  name = "training-cluster"
  setting {
    name  = "containerInsights"
    value = "enabled"
  }
}

locals {
  ecr_base = "${var.account_id}.dkr.ecr.${var.aws_region}.amazonaws.com/property-api"
}

resource "aws_ecs_task_definition" "blue" {
  family                   = "property-api-blue"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn            = aws_iam_role.ecs_task.arn

  container_definitions = jsonencode([{
    name         = "property-api"
    image        = "${local.ecr_base}:${var.blue_image_tag}"
    essential    = true
    portMappings = [{ containerPort = 8080, hostPort = 8080 }]
    environment = [
      { name = "APP_VERSION", value = var.blue_image_tag },
      { name = "AWS_REGION", value = var.aws_region },
      { name = "DYNAMODB_TABLE", value = aws_dynamodb_table.properties.name }
    ]
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.ecs.name
        "awslogs-region"        = var.aws_region
        "awslogs-stream-prefix" = "blue"
      }
    }
  }])
}

resource "aws_ecs_task_definition" "green" {
  family                   = "property-api-green"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = "256"
  memory                   = "512"
  execution_role_arn       = aws_iam_role.ecs_execution.arn
  task_role_arn            = aws_iam_role.ecs_task.arn

  container_definitions = jsonencode([{
    name         = "property-api"
    image        = "${local.ecr_base}:${var.green_image_tag}"
    essential    = true
    portMappings = [{ containerPort = 8080, hostPort = 8080 }]
    environment = [
      { name = "APP_VERSION", value = var.green_image_tag },
      { name = "AWS_REGION", value = var.aws_region },
      { name = "DYNAMODB_TABLE", value = aws_dynamodb_table.properties.name }
    ]
    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.ecs.name
        "awslogs-region"        = var.aws_region
        "awslogs-stream-prefix" = "green"
      }
    }
  }])
}

resource "aws_ecs_service" "blue" {
  name            = "property-api-blue"
  cluster         = aws_ecs_cluster.training.id
  task_definition = aws_ecs_task_definition.blue.arn
  desired_count   = var.blue_desired_count
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = module.vpc.private_subnets
    security_groups  = [aws_security_group.ecs.id]
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.blue.arn
    container_name   = "property-api"
    container_port   = 8080
  }

  depends_on = [aws_lb_listener.http, aws_lb_listener.preview]
}

resource "aws_ecs_service" "green" {
  name            = "property-api-green"
  cluster         = aws_ecs_cluster.training.id
  task_definition = aws_ecs_task_definition.green.arn
  desired_count   = var.green_desired_count
  launch_type     = "FARGATE"

  network_configuration {
    subnets          = module.vpc.private_subnets
    security_groups  = [aws_security_group.ecs.id]
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = aws_lb_target_group.green.arn
    container_name   = "property-api"
    container_port   = 8080
  }

  depends_on = [aws_lb_listener.http, aws_lb_listener.preview]
}