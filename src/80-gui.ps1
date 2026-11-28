# ---------------------------------------------------------------------------
# GUI WPF: janela sem moldura (WindowChrome), menu no topo, páginas e diálogo
# próprio. O trabalho pesado roda num runspace separado; log e progresso
# voltam por uma hashtable sincronizada. Os ícones dos apps baixam num
# segundo runspace e ficam em cache em StateDir\icons.
# ---------------------------------------------------------------------------

$global:FriasXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Frias.dev PC Setup" Width="1280" Height="820" MinWidth="1180" MinHeight="660"
        WindowStartupLocation="CenterScreen" WindowStyle="None" ResizeMode="CanResize"
        Background="#ECE9D8" Foreground="#000000" UseLayoutRounding="True" SnapsToDevicePixels="True"
        TextOptions.TextFormattingMode="Display"
        FontFamily="Tahoma" FontSize="12.5">
  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="30" ResizeBorderThickness="6" GlassFrameThickness="0" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>

  <Window.Resources>
    <FontFamily x:Key="Icons">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>
    <FontFamily x:Key="Display">Trebuchet MS, Tahoma</FontFamily>
    <FontFamily x:Key="Mono">Lucida Console, Consolas</FontFamily>

    <!-- cores do tema (inspirado no visual azul clássico) -->
    <LinearGradientBrush x:Key="TitleBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#0997FF" Offset="0"/>
      <GradientStop Color="#0053EE" Offset="0.12"/>
      <GradientStop Color="#0050EE" Offset="0.5"/>
      <GradientStop Color="#066AFF" Offset="0.88"/>
      <GradientStop Color="#0047D6" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="ToolbarBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#FBFAF6" Offset="0"/>
      <GradientStop Color="#EAE7DA" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="ButtonBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#FFFFFF" Offset="0"/>
      <GradientStop Color="#F3F3EE" Offset="0.6"/>
      <GradientStop Color="#D6D0C5" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="ButtonPressBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#E5E4DE" Offset="0"/>
      <GradientStop Color="#E3E2DA" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="GoBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#5FC85B" Offset="0"/>
      <GradientStop Color="#36A532" Offset="0.45"/>
      <GradientStop Color="#2C8E29" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="GoHoverBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#78D873" Offset="0"/>
      <GradientStop Color="#44B840" Offset="0.45"/>
      <GradientStop Color="#35A231" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="BoxHeadBrush" StartPoint="0,0" EndPoint="1,0">
      <GradientStop Color="#FFFFFF" Offset="0"/>
      <GradientStop Color="#C6D3F7" Offset="1"/>
    </LinearGradientBrush>
    <LinearGradientBrush x:Key="PageBrush" StartPoint="0,0" EndPoint="0,1">
      <GradientStop Color="#F4F7FE" Offset="0"/>
      <GradientStop Color="#E4EBFB" Offset="1"/>
    </LinearGradientBrush>

    <!-- botão clássico: degradê claro, borda azul-escura, brilho laranja ao passar o mouse -->
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Background" Value="{StaticResource ButtonBrush}"/>
      <Setter Property="BorderBrush" Value="#003C74"/>
      <Setter Property="Padding" Value="14,5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="MinWidth" Value="76"/>
      <Setter Property="HorizontalContentAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="3">
              <Border x:Name="glow" BorderBrush="Transparent" BorderThickness="2" CornerRadius="2">
                <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/>
              </Border>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="glow" Property="BorderBrush" Value="#F8B330"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Background" Value="{StaticResource ButtonPressBrush}"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Foreground" Value="#ACA899"/><Setter TargetName="bd" Property="BorderBrush" Value="#C9C7BA"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- botão verde grande (aplicar) -->
    <Style x:Key="Primary" TargetType="Button">
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontFamily" Value="{StaticResource Display}"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="FontStyle" Value="Italic"/>
      <Setter Property="Padding" Value="24,8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{StaticResource GoBrush}" BorderBrush="#1E6B1B" BorderThickness="1" CornerRadius="4,14,14,4">
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center">
                <ContentPresenter.Effect><DropShadowEffect ShadowDepth="1" BlurRadius="2" Opacity="0.6" Color="#0C3A0A"/></ContentPresenter.Effect>
              </ContentPresenter>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="{StaticResource GoHoverBrush}"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- link azul sublinhado ao passar o mouse -->
    <Style x:Key="Link" TargetType="Button">
      <Setter Property="Foreground" Value="#0B4FC4"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border Background="Transparent" Padding="0,2"><ContentPresenter x:Name="cp" VerticalAlignment="Center"/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#3D85F5"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- botões da barra de título -->
    <Style x:Key="Chrome" TargetType="Button">
      <Setter Property="Width" Value="23"/>
      <Setter Property="Height" Value="23"/>
      <Setter Property="Margin" Value="2,0"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontFamily" Value="{StaticResource Icons}"/>
      <Setter Property="FontSize" Value="9"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" BorderBrush="White" BorderThickness="1" CornerRadius="3">
              <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#5A8CF7" Offset="0"/><GradientStop Color="#2161E8" Offset="1"/></LinearGradientBrush>
              </Border.Background>
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#6FA0FF"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="ChromeClose" TargetType="Button" BasedOn="{StaticResource Chrome}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" BorderBrush="White" BorderThickness="1" CornerRadius="3">
              <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#E8806A" Offset="0"/><GradientStop Color="#C4381E" Offset="1"/></LinearGradientBrush>
              </Border.Background>
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#F08A73"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="TextBox">
      <Setter Property="Background" Value="#FFFFFF"/>
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="BorderBrush" Value="#7F9DB9"/>
      <Setter Property="CaretBrush" Value="#000000"/>
      <Setter Property="SelectionBrush" Value="#316AC5"/>
      <Setter Property="Padding" Value="6,0"/>
      <Setter Property="MinHeight" Value="26"/>
      <Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1">
              <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#316AC5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- caixa de marcar clássica: quadrado branco, borda azul, visto verde -->
    <Style x:Key="Check" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Border x:Name="box" Width="14" Height="14" BorderBrush="#1C5180" BorderThickness="1" VerticalAlignment="Center">
                <Border.Background>
                  <LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#DCDCD7" Offset="0"/><GradientStop Color="#FFFFFF" Offset="1"/></LinearGradientBrush>
                </Border.Background>
                <TextBlock x:Name="mk" Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="10" FontWeight="Bold" Foreground="#21A121" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
              </Border>
              <ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="box" Property="BorderBrush" Value="#F8B330"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="mk" Property="Visibility" Value="Visible"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <!-- "Switch" vira a mesma caixa de marcar, com o texto do lado -->
    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <Border x:Name="box" Width="14" Height="14" BorderBrush="#1C5180" BorderThickness="1" VerticalAlignment="Top" Margin="0,2,10,0">
                <Border.Background>
                  <LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#DCDCD7" Offset="0"/><GradientStop Color="#FFFFFF" Offset="1"/></LinearGradientBrush>
                </Border.Background>
                <TextBlock x:Name="mk" Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="10" FontWeight="Bold" Foreground="#21A121" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
              </Border>
              <ContentPresenter Grid.Column="1" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="box" Property="BorderBrush" Value="#F8B330"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="mk" Property="Visibility" Value="Visible"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- bloco de app: seleção azul-clara com borda azul, como no Explorer clássico -->
    <Style x:Key="Tile" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Border x:Name="bd" Background="#FFFFFF" BorderBrush="#C9D6F2" BorderThickness="1" CornerRadius="3" Padding="10,8">
              <Grid>
                <ContentPresenter VerticalAlignment="Center"/>
                <Border x:Name="box" Width="14" Height="14" BorderBrush="#1C5180" BorderThickness="1" Background="White" HorizontalAlignment="Right" VerticalAlignment="Top">
                  <TextBlock x:Name="mk" Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="10" FontWeight="Bold" Foreground="#21A121" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
                </Border>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#F8B330"/><Setter TargetName="bd" Property="Background" Value="#FFFDF5"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#D9E5FB"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="#316AC5"/>
                <Setter TargetName="mk" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Row" TargetType="CheckBox" BasedOn="{StaticResource Check}"/>

    <!-- pílula liga/desliga (kits e linguagens): botão que fica afundado e azul quando marcado -->
    <Style x:Key="Pill" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Margin" Value="0,0,6,6"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Border x:Name="bd" Background="{StaticResource ButtonBrush}" BorderBrush="#003C74" BorderThickness="1" CornerRadius="3" Padding="11,5">
              <StackPanel Orientation="Horizontal">
                <TextBlock x:Name="mk" Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="10" FontWeight="Bold" VerticalAlignment="Center" Margin="0,0,6,0" Visibility="Collapsed"/>
                <ContentPresenter VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#E59700"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#316AC5"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="#0A246A"/>
                <Setter Property="Foreground" Value="#FFFFFF"/>
                <Setter TargetName="mk" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- barra de ferramentas: botão que "levanta" ao passar o mouse e fica afundado quando ativo -->
    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="GroupName" Value="nav"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="3" Padding="9,5" Margin="1,0">
              <StackPanel Orientation="Horizontal">
                <Image x:Name="ic" Source="{TemplateBinding Tag}" Width="16" Height="16" RenderOptions.BitmapScalingMode="NearestNeighbor" VerticalAlignment="Center" Margin="0,0,6,0"/>
                <ContentPresenter VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#FFFFFF"/><Setter TargetName="bd" Property="BorderBrush" Value="#CECEC3"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="Background" Value="#E3E2D9"/><Setter TargetName="bd" Property="BorderBrush" Value="#9D9D92"/><Setter Property="FontWeight" Value="Bold"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="NavIcon" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#215DC6"/>
      <Setter Property="GroupName" Value="nav"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontFamily" Value="{StaticResource Icons}"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="3" Width="32" Height="30" Margin="1,0">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#FFFFFF"/><Setter TargetName="bd" Property="BorderBrush" Value="#CECEC3"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="Background" Value="#E3E2D9"/><Setter TargetName="bd" Property="BorderBrush" Value="#9D9D92"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- botões segmentados (idioma) -->
    <Style x:Key="Seg" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="11.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="{StaticResource ButtonBrush}" BorderBrush="#003C74" BorderThickness="1" Padding="9,3" Margin="0,0,-1,0">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#E59700"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="Background" Value="#316AC5"/><Setter Property="Foreground" Value="#FFFFFF"/><Setter Property="FontWeight" Value="Bold"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- abas clássicas: a ativa fica branca, colada no conteúdo, com faixa laranja em cima -->
    <Style x:Key="Tab" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Margin" Value="0,0,2,0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" BorderBrush="#919B9C" BorderThickness="1,1,1,0" CornerRadius="3,3,0,0" Padding="10,4" Margin="0,3,0,0">
              <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#FFFFFF" Offset="0"/><GradientStop Color="#ECEBE6" Offset="1"/></LinearGradientBrush>
              </Border.Background>
              <Grid>
                <Border x:Name="top" Height="3" VerticalAlignment="Top" Margin="-10,-4,-10,0" CornerRadius="3,3,0,0" Background="#FFC83C" Visibility="Collapsed"/>
                <ContentPresenter VerticalAlignment="Center"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="top" Property="Visibility" Value="Visible"/><Setter TargetName="top" Property="Background" Value="#F8B330"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#FFFFFF"/>
                <Setter TargetName="bd" Property="Margin" Value="0,0,0,-1"/>
                <Setter TargetName="bd" Property="Padding" Value="10,6"/>
                <Setter TargetName="top" Property="Visibility" Value="Visible"/>
                <Setter TargetName="top" Property="Margin" Value="-10,-6,-10,0"/>
                <Setter Property="FontWeight" Value="Bold"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Chip" TargetType="RadioButton" BasedOn="{StaticResource Tab}"/>

    <!-- opção redonda clássica, bolinha verde -->
    <Style x:Key="Option" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,20,6"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Grid Width="14" Height="14" VerticalAlignment="Center">
                <Ellipse x:Name="ring" Stroke="#1C5180" StrokeThickness="1">
                  <Ellipse.Fill><LinearGradientBrush StartPoint="0,0" EndPoint="1,1"><GradientStop Color="#DCDCD7" Offset="0"/><GradientStop Color="#FFFFFF" Offset="1"/></LinearGradientBrush></Ellipse.Fill>
                </Ellipse>
                <Ellipse x:Name="dot" Width="6" Height="6" Fill="#21A121" Visibility="Collapsed"/>
              </Grid>
              <ContentPresenter Margin="7,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ring" Property="Stroke" Value="#F8B330"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="dot" Property="Visibility" Value="Visible"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ponto de partida (perfil) -->
    <Style x:Key="PresetCard" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="GroupName" Value="preset"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="#FFFFFF" BorderBrush="#C9D6F2" BorderThickness="1" CornerRadius="3" Padding="12,10" Margin="0,0,0,6">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <Grid Width="14" Height="14" VerticalAlignment="Top" Margin="0,2,12,0">
                  <Ellipse x:Name="ring" Stroke="#1C5180" StrokeThickness="1" Fill="White"/>
                  <Ellipse x:Name="dot" Width="6" Height="6" Fill="#21A121" Visibility="Collapsed"/>
                </Grid>
                <ContentPresenter Grid.Column="1"/>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#F8B330"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#D9E5FB"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="#316AC5"/>
                <Setter TargetName="dot" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- barra de rolagem azul clássica -->
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="15"/>
      <Setter Property="MinWidth" Value="15"/>
      <Setter Property="Background" Value="#F4F3EE"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Border Background="#F4F3EE">
              <Track x:Name="PART_Track" IsDirectionReversed="True">
                <Track.Thumb>
                  <Thumb><Thumb.Template><ControlTemplate TargetType="Thumb">
                    <Border CornerRadius="3" BorderBrush="#9EB4E6" BorderThickness="1" Margin="1,1">
                      <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="1,0"><GradientStop Color="#C9D8FC" Offset="0"/><GradientStop Color="#B6CAF8" Offset="1"/></LinearGradientBrush></Border.Background>
                    </Border>
                  </ControlTemplate></Thumb.Template></Thumb>
                </Track.Thumb>
              </Track>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="MinWidth" Value="0"/>
          <Setter Property="Height" Value="15"/>
          <Setter Property="MinHeight" Value="15"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Border Background="#F4F3EE">
                  <Track x:Name="PART_Track">
                    <Track.Thumb>
                      <Thumb><Thumb.Template><ControlTemplate TargetType="Thumb">
                        <Border CornerRadius="3" BorderBrush="#9EB4E6" BorderThickness="1" Margin="1,1">
                          <Border.Background><LinearGradientBrush StartPoint="0,0" EndPoint="0,1"><GradientStop Color="#C9D8FC" Offset="0"/><GradientStop Color="#B6CAF8" Offset="1"/></LinearGradientBrush></Border.Background>
                        </Border>
                      </ControlTemplate></Thumb.Template></Thumb>
                    </Track.Thumb>
                  </Track>
                </Border>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>

    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="#FFFFE1"/>
      <Setter Property="Foreground" Value="#000000"/>
      <Setter Property="BorderBrush" Value="#000000"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="6,3"/>
    </Style>

    <Style TargetType="ListBox">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Foreground" Value="#000000"/>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="bd" Padding="8,4" Background="Transparent"><ContentPresenter/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#EEF3FD"/></Trigger>
              <Trigger Property="IsSelected" Value="True"><Setter TargetName="bd" Property="Background" Value="#316AC5"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- barra de progresso de blocos verdes -->
    <Style TargetType="ProgressBar">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid>
              <Border x:Name="PART_Track" Background="Transparent"/>
              <Border x:Name="PART_Indicator" HorizontalAlignment="Left">
                <Border.Background>
                  <VisualBrush TileMode="Tile" Viewport="0,0,10,4" ViewportUnits="Absolute">
                    <VisualBrush.Visual>
                      <Grid Width="10" Height="4"><Rectangle Width="8" Height="4" Fill="#2FB82B" HorizontalAlignment="Left"/></Grid>
                    </VisualBrush.Visual>
                  </VisualBrush>
                </Border.Background>
              </Border>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- caixa de seção, como os painéis de tarefas clássicos -->
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="#FFFFFF"/>
      <Setter Property="BorderBrush" Value="#B9C9EF"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="4"/>
      <Setter Property="Padding" Value="16,14"/>
      <Setter Property="Margin" Value="0,0,0,12"/>
    </Style>
    <Style x:Key="Box" TargetType="Border">
      <Setter Property="Background" Value="#FFFFE1"/>
      <Setter Property="BorderBrush" Value="#E2C822"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="3"/>
    </Style>
    <Style x:Key="H1" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="{StaticResource Display}"/>
      <Setter Property="FontSize" Value="23"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="Foreground" Value="#003399"/>
    </Style>
    <Style x:Key="Sub" TargetType="TextBlock">
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Foreground" Value="#4D4D4D"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="Margin" Value="0,4,0,16"/>
      <Setter Property="HorizontalAlignment" Value="Left"/>
    </Style>
    <Style x:Key="H2" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="{StaticResource Display}"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="Foreground" Value="#215DC6"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="FontSize" Value="11.5"/>
      <Setter Property="Foreground" Value="#7A7A7A"/>
      <Setter Property="Margin" Value="10,14,0,4"/>
    </Style>
    <Style x:Key="Muted" TargetType="TextBlock">
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Foreground" Value="#5A5A5A"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
  </Window.Resources>

  <Border x:Name="root" BorderBrush="#0831D9" BorderThickness="3,0,3,3">
    <Grid>
      <Grid>
        <Grid.RowDefinitions><RowDefinition Height="30"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

        <!-- ===================== BARRA DE TÍTULO ===================== -->
        <Border Grid.Row="0" Background="{StaticResource TitleBrush}" Margin="-3,0">
          <DockPanel>
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,6,0">
              <Button x:Name="btnMin" Style="{StaticResource Chrome}" Content="&#xE921;"/>
              <Button x:Name="btnMax" Style="{StaticResource Chrome}" Content="&#xE922;"/>
              <Button x:Name="btnClose" Style="{StaticResource ChromeClose}" Content="&#xE8BB;"/>
            </StackPanel>
            <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="9,0,0,0">
              <Border Width="18" Height="18" CornerRadius="4" Background="#FFFFFF" Margin="0,0,7,0">
                <TextBlock Text="f" FontFamily="Trebuchet MS" FontWeight="Bold" FontStyle="Italic" FontSize="14" Foreground="#0B4FC4" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-2,0,0"/>
              </Border>
              <TextBlock Text="frias.dev setup" FontFamily="Trebuchet MS" FontWeight="Bold" FontSize="13.5" Foreground="White" VerticalAlignment="Center">
                <TextBlock.Effect><DropShadowEffect ShadowDepth="1" BlurRadius="1" Opacity="0.7" Color="#0A1C5A"/></TextBlock.Effect>
              </TextBlock>
            </StackPanel>
          </DockPanel>
        </Border>

        <!-- ===================== BARRA DE FERRAMENTAS ===================== -->
        <Border Grid.Row="1" Background="{StaticResource ToolbarBrush}" BorderBrush="#C5C2B2" BorderThickness="0,0,0,1" Padding="10,5">
          <DockPanel>
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
              <RadioButton x:Name="navUndo" Style="{StaticResource NavIcon}" Content="&#xE7A7;" ToolTip="Desfazer"/>
              <RadioButton x:Name="navLog" Style="{StaticResource NavIcon}" Content="&#xE81C;" ToolTip="Log"/>
              <RadioButton x:Name="navSettings" Style="{StaticResource NavIcon}" Content="&#xE713;" ToolTip="Configurações"/>
              <StackPanel Orientation="Horizontal" Margin="10,0,0,0" VerticalAlignment="Center">
                <RadioButton x:Name="rbLangPt" Style="{StaticResource Seg}" GroupName="lang" Content="PT"/>
                <RadioButton x:Name="rbLangEn" Style="{StaticResource Seg}" GroupName="lang" Content="EN"/>
              </StackPanel>
            </StackPanel>
            <WrapPanel VerticalAlignment="Center">
              <RadioButton x:Name="navHome"    Style="{StaticResource Nav}" Content="Início" IsChecked="True"/>
              <RadioButton x:Name="navApps"    Style="{StaticResource Nav}" Content="Apps"/>
              <RadioButton x:Name="navTweaks"  Style="{StaticResource Nav}" Content="Ajustes"/>
              <RadioButton x:Name="navBloat"   Style="{StaticResource Nav}" Content="Apps de fábrica"/>

              <RadioButton x:Name="navSystem"  Style="{StaticResource Nav}" Content="Sistema"/>
              <RadioButton x:Name="navDev"     Style="{StaticResource Nav}" Content="Pra dev"/>
              <Border Width="1" Height="22" Background="#C5C2B2" Margin="6,0"/>
              <RadioButton x:Name="navMaint"   Style="{StaticResource Nav}" GroupName="navmaint" Content="Manutenção ▾"/>
              <RadioButton x:Name="navStartup" Style="{StaticResource Nav}" Content="Inicialização" Visibility="Collapsed"/>
              <RadioButton x:Name="navDiag"    Style="{StaticResource Nav}" Content="Diagnóstico" Visibility="Collapsed"/>
              <RadioButton x:Name="navReport"  Style="{StaticResource Nav}" Content="Antes e depois" Visibility="Collapsed"/>
            </WrapPanel>
            <TextBlock x:Name="txtCrumb" Visibility="Collapsed"/>
          </DockPanel>
        </Border>
        <Border Grid.Row="2" Background="{StaticResource PageBrush}"/>
        <Grid Grid.Row="2" Margin="28,18,16,0">
          <!-- INÍCIO: duas colunas -->
          <ScrollViewer x:Name="pageHome" VerticalScrollBarVisibility="Auto">
            <Grid Margin="0,0,20,28">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="48"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              <StackPanel Grid.Column="0">
                <TextBlock Text="Pra que você usa esse PC?" Style="{StaticResource H1}"/>
                <TextBlock Style="{StaticResource Sub}" Text="Escolha um ponto de partida. Ele só marca as opções nas outras telas, e nada muda até você clicar em Aplicar."/>
                <StackPanel x:Name="wpPresets"/>
              </StackPanel>
              <StackPanel Grid.Column="2" Margin="0,6,0,0">
                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <TextBlock Text="Primeiros passos" Style="{StaticResource H2}"/>
                    <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,10" Text="O que todo PC recém-formatado precisa. Roda antes dos apps, quando você clicar em Aplicar."/>
                    <CheckBox x:Name="chkWU" Style="{StaticResource Switch}" Margin="0,0,0,8">
                      <StackPanel>
                        <TextBlock Text="Atualizar o Windows e os drivers" FontWeight="Bold"/>
                        <TextBlock Style="{StaticResource Muted}" Text="Pode levar de 10 a 40 minutos na primeira vez."/>
                      </StackPanel>
                    </CheckBox>
                    <CheckBox x:Name="chkClock" Style="{StaticResource Switch}" Margin="0,0,0,8"><TextBlock Text="Fuso e relógio no automático"/></CheckBox>
                    <CheckBox x:Name="chkAbnt2" Style="{StaticResource Switch}" Margin="0,0,0,10"><TextBlock Text="Teclado ABNT2 (com ç) como padrão"/></CheckBox>
                    <Grid Margin="0,0,0,10">
                      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="200"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                      <TextBlock Text="Nome do PC" VerticalAlignment="Center" Margin="0,0,10,0"/>
                      <TextBox x:Name="txtPcName" Grid.Column="1"/>
                      <TextBlock x:Name="txtPcNameHint" Grid.Column="2" Style="{StaticResource Muted}" FontSize="11.5" VerticalAlignment="Center" Margin="10,0,0,0"/>
                    </Grid>
                    <WrapPanel>
                      <TextBlock Text="Tema do Windows:" VerticalAlignment="Center" Margin="0,0,12,6"/>
                      <RadioButton x:Name="rbThemeKeep" Style="{StaticResource Option}" GroupName="theme" Content="Não mexer" IsChecked="True"/>
                      <RadioButton x:Name="rbThemeLight" Style="{StaticResource Option}" GroupName="theme" Content="Claro"/>
                      <RadioButton x:Name="rbThemeDark" Style="{StaticResource Option}" GroupName="theme" Content="Escuro"/>
                    </WrapPanel>
                  </StackPanel>
                </Border>

                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <DockPanel Margin="0,0,0,14">
                      <Button x:Name="btnHomeDiag" DockPanel.Dock="Right" Style="{StaticResource Link}" Content="Ver diagnóstico" Visibility="Collapsed"/>
                      <TextBlock Text="Esse PC agora" Style="{StaticResource H2}"/>
                    </DockPanel>
                    <StackPanel x:Name="ugStats"/>
                  </StackPanel>
                </Border>


                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <TextBlock Text="Compartilhar o setup" Style="{StaticResource H2}"/>
                    <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,12" Text="Gera um comando com tudo que você marcou. Quem colar no PowerShell abre a ferramenta com as mesmas opções marcadas, e nada é aplicado sem confirmar. Serve também para levar para outro PC."/>
                    <WrapPanel>
                      <Button x:Name="btnShareCopy" Content="Copiar comando" Margin="0,0,8,8"/>
                      <Button x:Name="btnSharePaste" Content="Colar código ou link" Margin="0,0,8,8"/>
                      <Button x:Name="btnExport" Style="{StaticResource Link}" Content="Salvar em arquivo" Margin="8,0,14,8"/>
                      <Button x:Name="btnImport" Style="{StaticResource Link}" Content="Abrir arquivo" Margin="0,0,0,8"/>
                    </WrapPanel>
                  </StackPanel>
                </Border>
              </StackPanel>
            </Grid>
          </ScrollViewer>
          <!-- INSTALANDO / CONCLUSÃO -->
          <ScrollViewer x:Name="pageRun" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,20,28">
              <TextBlock x:Name="txtRunTitle" Text="Aplicando..." Style="{StaticResource H1}"/>
              <TextBlock x:Name="txtRunSub" Style="{StaticResource Sub}" Text="Pode deixar rodando. Dá para acompanhar cada etapa e cada app aqui."/>
              <Border x:Name="bdRunDone" Style="{StaticResource Box}" Padding="16,14" Margin="0,0,0,14" Visibility="Collapsed">
                <StackPanel>
                  <TextBlock x:Name="txtRunDone" FontWeight="Bold" FontSize="13.5" TextWrapping="Wrap"/>
                  <TextBlock x:Name="txtRunDoneSub" Margin="0,4,0,12" TextWrapping="Wrap" Foreground="#4D4D4D"/>
                  <WrapPanel>
                    <Button x:Name="btnRunRestart" Content="Reiniciar agora" FontWeight="Bold" Margin="0,0,8,8"/>
                    <Button x:Name="btnRunRetry" Content="Tentar de novo os que falharam" Margin="0,0,8,8"/>
                    <Button x:Name="btnRunDefaults" Content="Escolher navegador e apps padrão" Margin="0,0,8,8"/>
                    <Button x:Name="btnRunReport" Style="{StaticResource Link}" Content="Ver o relatório completo" Margin="8,0,14,8"/>
                    <Button x:Name="btnRunLog" Style="{StaticResource Link}" Content="Ver o log" Margin="0,0,0,8"/>
                  </WrapPanel>
                </StackPanel>
              </Border>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="340"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <Border Style="{StaticResource Card}" VerticalAlignment="Top">
                  <StackPanel>
                    <TextBlock Text="Etapas" Style="{StaticResource H2}" Margin="0,0,0,8"/>
                    <StackPanel x:Name="spRunSteps"/>
                  </StackPanel>
                </Border>
                <Border Grid.Column="2" Style="{StaticResource Card}" VerticalAlignment="Top">
                  <StackPanel>
                    <DockPanel Margin="0,0,0,8">
                      <TextBlock x:Name="txtRunAppsCount" DockPanel.Dock="Right" Foreground="#4D4D4D"/>
                      <TextBlock Text="Apps" Style="{StaticResource H2}"/>
                    </DockPanel>
                    <WrapPanel x:Name="wpRunApps"/>
                  </StackPanel>
                </Border>
              </Grid>
            </StackPanel>
          </ScrollViewer>

          <!-- DIAGNÓSTICO -->
          <ScrollViewer x:Name="pageDiag" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel>
            <StackPanel>
              <DockPanel Margin="0,0,20,0">
                <Button x:Name="btnDiagRun" DockPanel.Dock="Right" Content="Medir de novo" VerticalAlignment="Top"/>
                <TextBlock Text="Diagnóstico" Style="{StaticResource H1}"/>
              </DockPanel>
              <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,10" Text="O que está pesando nesse PC agora. Aqui é só leitura: o botão de cada item só marca o ajuste certo."/>
              <WrapPanel x:Name="wpDiagSummary" Margin="0,0,0,16"/>
            </StackPanel>
            
              <StackPanel Margin="0,0,20,28">
                <StackPanel x:Name="spDiagChart"/>
            <Border Style="{StaticResource Card}">
              <StackPanel>
                <CheckBox x:Name="chkFocus" Style="{StaticResource Switch}">
                  <StackPanel>
                    <TextBlock x:Name="txtFocusTitle" Text="Modo Foco" Style="{StaticResource H2}"/>
                    <TextBlock x:Name="txtFocusSub" Style="{StaticResource Muted}" Margin="0,3,0,0" Text="Fecha o que roda em segundo plano enquanto você joga ou renderiza. Desligou, volta tudo."/>
                  </StackPanel>
                </CheckBox>
                <WrapPanel x:Name="wpFocusOpts" Margin="0,12,0,0"/>
              </StackPanel>
            </Border>
                <StackPanel x:Name="spDiag"/>
              </StackPanel>

          </StackPanel></ScrollViewer>

          <!-- APPS -->
          <ScrollViewer x:Name="pageApps" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel>
            <StackPanel Margin="0,0,20,0">
              <DockPanel>
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
                  <Button x:Name="btnAppsUninstall" Content="Desinstalar"/>
                  <Button x:Name="btnAppsUpdate" Content="Atualizar" Margin="8,0,0,0"/>
                  <Button x:Name="btnAppsInstall" Content="Instalar agora" Margin="8,0,0,0"/>
                </StackPanel>
                <StackPanel>
                  <TextBlock Text="Apps" Style="{StaticResource H1}"/>
                  <TextBlock x:Name="txtAppsSub" Style="{StaticResource Muted}" Margin="0,4,0,0" Text="Marque o que quer instalar."/>
                </StackPanel>
              </DockPanel>
              <Border x:Name="bdGpu" Style="{StaticResource Box}" Padding="14,10" Margin="0,16,0,0" Visibility="Collapsed">
                <DockPanel>
                  <Image x:Name="imgGpu" DockPanel.Dock="Left" Width="32" Height="32" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="NearestNeighbor"/>
                  <Button x:Name="btnGpu" DockPanel.Dock="Right" VerticalAlignment="Center" Margin="12,0,0,0"/>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock x:Name="txtGpu" FontWeight="SemiBold" FontSize="13"/>
                    <TextBlock x:Name="txtGpuSub" Style="{StaticResource Muted}" Margin="0,2,0,0"/>
                  </StackPanel>
                </DockPanel>
              </Border>
              <StackPanel Margin="0,20,0,0">
                <DockPanel>
                  <TextBlock x:Name="txtKitsSel" DockPanel.Dock="Right" Foreground="#71717A" FontSize="12.5" VerticalAlignment="Bottom"/>
                  <TextBlock Text="Kits prontos" Style="{StaticResource H2}"/>
                </DockPanel>
                <TextBlock Style="{StaticResource Muted}" Margin="0,2,0,12" Text="Escolha um ou mais. Cada kit marca os apps dele; clicar de novo desmarca."/>
                <WrapPanel x:Name="wpKits"/>
              </StackPanel>
              <DockPanel Margin="0,12,0,0">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                  <CheckBox x:Name="chkInstalledOnly" Style="{StaticResource Check}" Margin="16,0,0,0"><TextBlock Text="Só os instalados" FontSize="12.5"/></CheckBox>
                  <CheckBox x:Name="chkFossOnly" Style="{StaticResource Check}" Margin="16,0,0,0"><TextBlock Text="Só código aberto" FontSize="12.5"/></CheckBox>
                </StackPanel>
                <Grid>
                  <TextBox x:Name="txtAppSearch" Padding="32,0,10,0" Height="36" VerticalAlignment="Center"/><TextBlock x:Name="txtSearchHint" Text="Buscar: chrome, obs, vscode…" Foreground="#A1A1AA" VerticalAlignment="Center" Margin="34,0,0,0" IsHitTestVisible="False"/>
                  <TextBlock Text="&#xE721;" FontFamily="{StaticResource Icons}" Foreground="#A1A1AA" VerticalAlignment="Center" Margin="11,0,0,0" IsHitTestVisible="False"/>
                </Grid>
              </DockPanel>
              <DockPanel Margin="0,10,0,0">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
                  <Button x:Name="btnAppsSelectUpdates" Style="{StaticResource Link}" Foreground="#2563EB" Margin="0,0,14,0" Visibility="Collapsed"/>
                  <Button x:Name="btnAppsUpgrade" Style="{StaticResource Link}" Content="Atualizar tudo" Margin="0,0,14,0"/>
                  <Button x:Name="btnAppsNone" Style="{StaticResource Link}" Content="Desmarcar tudo"/>
                </StackPanel>
                <TextBlock x:Name="txtAppsUpdInfo" Foreground="#A1A1AA" FontSize="12" VerticalAlignment="Center"/>
              </DockPanel>
              <Border BorderBrush="#919B9C" BorderThickness="0,0,0,1" Margin="0,12,0,0">
                <WrapPanel x:Name="wpAppCats"/>
              </Border>
            </StackPanel>
            <StackPanel x:Name="spApps" Margin="0,8,20,28"/>
          </StackPanel></ScrollViewer>

          <!-- AJUSTES (tweaks) -->
          <ScrollViewer x:Name="pageTweaks" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel>
            <StackPanel Margin="0,0,20,0">
              <DockPanel>
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
                  <Button x:Name="btnTweakSafe" Content="Marcar os seguros"/>
                  <Button x:Name="btnTweakNone" Content="Desmarcar tudo" Margin="8,0,0,0"/>
                </StackPanel>
                <TextBlock Text="Ajustes" Style="{StaticResource H1}"/>
              </DockPanel>
              <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,14" Text="Cada ajuste guarda como estava antes, então dá para desfazer um por um."/>
              <Border BorderBrush="#919B9C" BorderThickness="0,0,0,1">
                <StackPanel Orientation="Horizontal">
                  <RadioButton x:Name="rbLvAll" Style="{StaticResource Tab}" GroupName="lv" Content="Todos" IsChecked="True"/>
                  <RadioButton x:Name="rbLvSafe" Style="{StaticResource Tab}" GroupName="lv" Content="Seguros"/>
                  <RadioButton x:Name="rbLvAdv" Style="{StaticResource Tab}" GroupName="lv" Content="Avançados"/>
                  <RadioButton x:Name="rbLvAgg" Style="{StaticResource Tab}" GroupName="lv" Content="Agressivos"/>
                </StackPanel>
              </Border>
            </StackPanel>
            <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="0"/></Grid.ColumnDefinitions><StackPanel x:Name="spTweaks" Margin="0,0,20,28"/></Grid>
          </StackPanel></ScrollViewer>

          <!-- APPS DE FÁBRICA -->
          <DockPanel x:Name="pageBloat" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Apps de fábrica" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Apps que vieram com o Windows. O que estiver em &quot;Nunca remover&quot; fica, mesmo se você marcar."/>
            </StackPanel>
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="40"/><ColumnDefinition Width="280"/></Grid.ColumnDefinitions>
              <ScrollViewer Grid.Column="0" VerticalScrollBarVisibility="Auto">
                <StackPanel Margin="0,0,8,28">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Os de sempre" Style="{StaticResource H2}" Margin="0,0,0,10"/>
                      <WrapPanel x:Name="wpBloat"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Outros apps da Store nesse PC" Style="{StaticResource H2}"/>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,10" Text="Só marque o que você reconhece."/>
                      <WrapPanel x:Name="wpBloatOther"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
              </ScrollViewer>
              <StackPanel Grid.Column="2" Margin="0,0,20,0">
                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <TextBlock Text="Nunca remover" Style="{StaticResource H2}"/>
                    <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,10" Text="Um nome por linha. Aceita *."/>
                    <TextBox x:Name="txtNeverRemove" Height="260" Padding="10,8" VerticalContentAlignment="Top" AcceptsReturn="True" VerticalScrollBarVisibility="Auto" FontFamily="{StaticResource Mono}" FontSize="11.5"/>
                    <CheckBox x:Name="chkDeprovision" Style="{StaticResource Switch}" Margin="0,14,0,0">
                      <TextBlock Text="Remover também para contas novas" TextWrapping="Wrap" FontSize="12.5"/>
                    </CheckBox>
                    <TextBlock Style="{StaticResource Muted}" Margin="0,14,0,0" Foreground="#B45309" Text="Remover não tem desfazer. Se precisar de volta, é só baixar na Microsoft Store."/>
                  </StackPanel>
                </Border>
              </StackPanel>
            </Grid>
          </DockPanel>

          <!-- INICIALIZAÇÃO -->
          <ScrollViewer x:Name="pageStartup" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel>
            <StackPanel>
              <TextBlock Text="Inicialização" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="O que abre junto com o Windows. Desligar aqui é igual ao Gerenciador de Tarefas: dá para religar quando quiser."/>
            </StackPanel>
            
              <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="0"/></Grid.ColumnDefinitions><StackPanel Margin="0,0,20,28">
                <StackPanel x:Name="spStartupChart"/>
                <Border Style="{StaticResource Card}" Padding="0,4,0,0"><StackPanel x:Name="spStartup"/></Border>
              </StackPanel></Grid>

          </StackPanel></ScrollViewer>

          <!-- PRA DEV -->
          <ScrollViewer x:Name="pageDev" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel>
            <StackPanel>
              <TextBlock Text="Pra dev" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Escolha suas linguagens e a ferramenta cuida do resto: instala o que falta, limpa cache e tira as pastas certas do antivírus."/>
            </StackPanel>
            
              <StackPanel Margin="0,0,20,28">
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <TextBlock Text="Com o que você programa?" Style="{StaticResource H2}"/>
                  <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,14" Text="Marque quantas quiser. Cada uma marca os apps dela em Apps, a limpeza do cache dela e as pastas que o antivírus pode pular."/>
                  <WrapPanel x:Name="wpStacks"/>
                  <StackPanel x:Name="spStacksFound" Orientation="Horizontal" Margin="0,4,0,0" Visibility="Collapsed">
                    <TextBlock x:Name="txtStacksFound" Foreground="#71717A" FontSize="12.5" VerticalAlignment="Center"/>
                    <Button x:Name="btnStacksFound" Style="{StaticResource Link}" Foreground="#2563EB" Content="Marcar essas" Margin="10,0,0,0"/>
                  </StackPanel>
                </StackPanel>
              </Border>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="48"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <CheckBox x:Name="chkWsl" Style="{StaticResource Switch}">
                        <StackPanel><TextBlock Text="Limitar a RAM do WSL e do Docker" Style="{StaticResource H2}"/><TextBlock Style="{StaticResource Muted}" Margin="0,3,0,0" Text="Sem limite, a VM pega até metade da memória. Isso grava o .wslconfig."/></StackPanel>
                      </CheckBox>
                      <Grid Margin="0,16,0,0">
                        <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/></Grid.ColumnDefinitions>
                        <StackPanel Grid.Column="0"><TextBlock Style="{StaticResource Muted}" Text="RAM (GB)" Margin="0,0,0,6"/><TextBox x:Name="txtWslMem"/></StackPanel>
                        <StackPanel Grid.Column="2"><TextBlock Style="{StaticResource Muted}" Text="CPUs" Margin="0,0,0,6"/><TextBox x:Name="txtWslCpu"/></StackPanel>
                        <StackPanel Grid.Column="4"><TextBlock Style="{StaticResource Muted}" Text="Swap (GB)" Margin="0,0,0,6"/><TextBox x:Name="txtWslSwap"/></StackPanel>
                        <StackPanel Grid.Column="6"><TextBlock Style="{StaticResource Muted}" Text="Desliga em (s)" Margin="0,0,0,6"/><TextBox x:Name="txtWslIdle"/></StackPanel>
                      </Grid>
                      <TextBlock Style="{StaticResource Muted}" Text="Devolver RAM pro Windows" Margin="0,16,0,8"/>
                      <WrapPanel>
                        <RadioButton x:Name="rbReclaimDrop" Style="{StaticResource Option}" GroupName="reclaim" Content="na hora (dropCache)" IsChecked="True"/>
                        <RadioButton x:Name="rbReclaimGradual" Style="{StaticResource Option}" GroupName="reclaim" Content="aos poucos"/>
                        <RadioButton x:Name="rbReclaimOff" Style="{StaticResource Option}" GroupName="reclaim" Content="não devolver"/>
                      </WrapPanel>
                      <CheckBox x:Name="chkWslSparse" Style="{StaticResource Switch}" Margin="0,12,0,0"><TextBlock Text="Disco que encolhe sozinho (sparse)" FontSize="12.5"/></CheckBox>
                      <CheckBox x:Name="chkWslShutdown" Style="{StaticResource Switch}" Margin="0,10,0,0"><TextBlock Text="Reiniciar o WSL no fim (fecha Docker e distros)" FontSize="12.5"/></CheckBox>
                      <TextBlock Style="{StaticResource Muted}" Text="Como está hoje" Margin="0,16,0,6"/>
                      <TextBox x:Name="txtWslCurrent" IsReadOnly="True" Height="120" Padding="10,8" VerticalContentAlignment="Top" FontFamily="{StaticResource Mono}" FontSize="11.5" VerticalScrollBarVisibility="Auto" Foreground="#52525B" Background="#FAFAFA"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Discos do Docker e do WSL" Style="{StaticResource H2}"/>
                      <TextBlock x:Name="txtDockerDisks" FontFamily="{StaticResource Mono}" FontSize="11.5" Foreground="#52525B" Margin="0,10,0,0" TextWrapping="Wrap" Text="..."/>
                      <CheckBox x:Name="chkCompact" Style="{StaticResource Switch}" Margin="0,14,0,0"><TextBlock Text="Compactar os discos (fecha Docker e WSL)" FontSize="12.5"/></CheckBox>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,12,0,10" Text="Pra mudar o disco de lugar sem perder imagens: Docker Desktop › Settings › Resources › Advanced › Disk image location."/>
                      <Button x:Name="btnDockerSettings" Content="Abrir o Docker Desktop" HorizontalAlignment="Left"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
                <StackPanel Grid.Column="2">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <DockPanel>
                        <Button x:Name="btnMeasure" DockPanel.Dock="Right" Content="Medir tamanhos" VerticalAlignment="Top"/>
                        <StackPanel><TextBlock Text="Limpeza" Style="{StaticResource H2}"/><TextBlock Style="{StaticResource Muted}" Margin="0,3,0,0" Text="Cache e temporários. Apagou, não volta."/></StackPanel>
                      </DockPanel>
                      <StackPanel x:Name="spDiskBar" Margin="0,16,0,4"/>
                      <StackPanel x:Name="spCleanup" Margin="0,4,0,0"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Pastas que o antivírus ignora" Style="{StaticResource H2}"/>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,10" Text="Deixa npm install, go build e Docker bem mais rápidos. Só código e cache, nunca Downloads."/>
                      <Border Style="{StaticResource Box}" Padding="4">
                        <ListBox x:Name="lbExcl" Height="150" FontFamily="{StaticResource Mono}" FontSize="11.5"/>
                      </Border>
                      <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
                        <Button x:Name="btnExclAdd" Content="Adicionar pasta"/>
                        <Button x:Name="btnExclRemove" Content="Tirar da lista" Margin="8,0,0,0"/>
                      </StackPanel>
                    </StackPanel>
                  </Border>
                </StackPanel>
              </Grid>
              </StackPanel>

          </StackPanel></ScrollViewer>

          <!-- SISTEMA -->
          <ScrollViewer x:Name="pageSystem" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,20,28">
              <TextBlock Text="Sistema" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Atualizações, DNS, recursos do Windows e reparos."/>
              <TextBlock x:Name="txtSysState" Foreground="#A1A1AA" FontSize="12" Margin="0,-12,0,10"/>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="48"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <DockPanel>
                        <TextBlock x:Name="txtUpdState" DockPanel.Dock="Right" Foreground="#71717A" FontSize="12"/>
                        <TextBlock Text="Windows Update" Style="{StaticResource H2}"/>
                      </DockPanel>
                      <WrapPanel Margin="0,14,0,0">
                        <RadioButton x:Name="rbUpdDefault" Style="{StaticResource Option}" GroupName="upd" Content="Normal" IsChecked="True"/>
                        <RadioButton x:Name="rbUpdSecurity" Style="{StaticResource Option}" GroupName="upd" Content="Só segurança"/>
                        <RadioButton x:Name="rbUpdPause" Style="{StaticResource Option}" GroupName="upd" Content="Pausar 5 semanas"/>
                      </WrapPanel>
                      <TextBlock x:Name="txtUpdDesc" Style="{StaticResource Muted}" Margin="0,4,0,12"/>
                      <Button x:Name="btnUpdApply" Content="Usar essa opção" HorizontalAlignment="Left"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <DockPanel>
                        <TextBlock x:Name="txtDnsState" DockPanel.Dock="Right" Foreground="#71717A" FontSize="12"/>
                        <TextBlock Text="DNS" Style="{StaticResource H2}"/>
                      </DockPanel>
                      <WrapPanel x:Name="wpDns" Margin="0,14,0,0"/>
                      <TextBlock x:Name="txtDnsDesc" Style="{StaticResource Muted}" Margin="0,4,0,12"/>
                      <Button x:Name="btnDnsApply" Content="Usar esse DNS" HorizontalAlignment="Left"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Reparos" Style="{StaticResource H2}"/>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,4" Text="Consertos comuns do Windows. Não mexem nos seus arquivos nem nas suas configurações."/>
                      <StackPanel x:Name="spFixes"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
                <StackPanel Grid.Column="2">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Recursos do Windows" Style="{StaticResource H2}"/>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,4" Text="Ligar ou desligar pede reinício. Dá para voltar em Desfazer."/>
                      <StackPanel x:Name="spFeatures"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Atalhos do Windows" Style="{StaticResource H2}" Margin="0,0,0,10"/>
                      <WrapPanel x:Name="wpPanels"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
              </Grid>
            </StackPanel>
          </ScrollViewer>

          <!-- ANTES E DEPOIS -->
          <ScrollViewer x:Name="pageReport" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel>
            <StackPanel Margin="0,0,20,0">
              <TextBlock Text="Antes e depois" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,14" Text="Compara o PC antes e depois do que você aplicou. O número que mais importa vem depois de reiniciar."/>
              <WrapPanel Margin="0,0,0,8">
                <Button x:Name="btnCompare" Content="Comparar com agora" Margin="0,0,8,8"/>
                <Button x:Name="btnBaseline" Content="Guardar o estado de agora" Margin="0,0,8,8"/>
                <Button x:Name="btnPostReboot" Content="Medir depois de reiniciar" Margin="0,0,8,8"/>
                <Button x:Name="btnShowPost" Content="Ver a medição pós-reinício" Margin="0,0,8,8" Visibility="Collapsed"/>
                <Button x:Name="btnOpenReports" Style="{StaticResource Link}" Content="Abrir a pasta dos relatórios" Margin="6,0,0,8"/>
              </WrapPanel>
            </StackPanel>
            
              <StackPanel Margin="0,0,20,28">
                <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="0"/></Grid.ColumnDefinitions><StackPanel x:Name="spReportChart"/></Grid>
                <Border Style="{StaticResource Card}">
                  <StackPanel>
                    <TextBlock Text="Detalhes" Style="{StaticResource H2}" Margin="0,0,0,10"/>
                    <TextBox x:Name="txtReport" IsReadOnly="True" VerticalContentAlignment="Top" Background="#FAFAFA" FontFamily="{StaticResource Mono}" FontSize="12" MinHeight="160"
                             HorizontalScrollBarVisibility="Auto" TextWrapping="NoWrap" Padding="14,12" Foreground="#3F3F46"
                             Text="Ainda não tem comparação. Aplique alguma coisa ou clique em Comparar com agora."/>
                  </StackPanel>
                </Border>
              </StackPanel>

          </StackPanel></ScrollViewer>

          <!-- DESFAZER -->
          <DockPanel x:Name="pageUndo" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top" Margin="0,0,20,0">
              <DockPanel>
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
                  <Button x:Name="btnUndoSel" Content="Desfazer os marcados"/>
                  <Button x:Name="btnUndoAll" Content="Desfazer tudo" Margin="8,0,0,0"/>
                </StackPanel>
                <TextBlock Text="Desfazer" Style="{StaticResource H1}"/>
              </DockPanel>
              <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,8" Text="Tudo que foi aplicado, com o valor de antes guardado."/>
              <Button x:Name="btnRestoreUi" Style="{StaticResource Link}" Content="Abrir a Restauração do Sistema do Windows" HorizontalAlignment="Left" Margin="0,0,0,16"/>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto">
              <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="0"/></Grid.ColumnDefinitions><Border Style="{StaticResource Card}" Margin="0,0,20,28" Padding="0,6,0,0" VerticalAlignment="Top"><StackPanel x:Name="spUndo"/></Border></Grid>
            </ScrollViewer>
          </DockPanel>

          <!-- LOG -->
          <DockPanel x:Name="pageLog" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Log" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,4,0,16" Text="Tudo que a ferramenta fez (ou faria, no modo teste)."/>
            </StackPanel>
            <TextBox x:Name="txtLog" IsReadOnly="True" VerticalContentAlignment="Top" Background="#FAFAFA" Margin="0,0,20,20" FontFamily="{StaticResource Mono}" FontSize="11.5"
                     VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" TextWrapping="NoWrap" Padding="14,12" Foreground="#3F3F46"/>
          </DockPanel>

          <!-- CONFIGURAÇÕES -->
          <ScrollViewer x:Name="pageSettings" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,20,28">
              <TextBlock Text="Configurações" Style="{StaticResource H1}" Margin="0,0,0,20"/>
              <Border Style="{StaticResource Card}">
                <CheckBox x:Name="chkDryRun" Style="{StaticResource Switch}">
                  <StackPanel>
                    <TextBlock Text="Modo teste" Style="{StaticResource H2}"/>
                    <TextBlock x:Name="txtDryHint" Style="{StaticResource Muted}" Margin="0,3,0,0" Text="Mostra no Log tudo o que seria feito, sem mudar nada no PC. Bom para conferir antes."/>
                  </StackPanel>
                </CheckBox>
              </Border>
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <TextBlock Text="Instalar apps com" Style="{StaticResource H2}"/>
                  <TextBlock Style="{StaticResource Muted}" Margin="0,3,0,10" Text="No automático, tenta o winget primeiro e, se der erro, o Chocolatey."/>
                  <WrapPanel>
                    <RadioButton x:Name="rbMgrAuto" Style="{StaticResource Option}" GroupName="mgr" Content="Automático" IsChecked="True"/>
                    <RadioButton x:Name="rbMgrWinget" Style="{StaticResource Option}" GroupName="mgr" Content="Só winget"/>
                    <RadioButton x:Name="rbMgrChoco" Style="{StaticResource Option}" GroupName="mgr" Content="Só Chocolatey"/>
                  </WrapPanel>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource Card}">
                <CheckBox x:Name="chkNoRestore" Style="{StaticResource Switch}">
                  <StackPanel><TextBlock Text="Seguir sem ponto de restauração" Style="{StaticResource H2}"/><TextBlock Style="{StaticResource Muted}" Margin="0,3,0,0" Text="Normalmente, se o Windows não conseguir criar o ponto de restauração, a ferramenta para e não aplica nada."/></StackPanel>
                </CheckBox>
              </Border>
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <TextBlock Text="Onde ficam os arquivos" Style="{StaticResource H2}"/>
                  <TextBlock x:Name="txtStatePath" Style="{StaticResource Muted}" Margin="0,3,0,12" FontFamily="{StaticResource Mono}"/>
                  <StackPanel Orientation="Horizontal">
                    <Button x:Name="btnOpenState" Content="Abrir a pasta"/>
                    <Button x:Name="btnClearIcons" Content="Baixar os ícones de novo" Margin="8,0,0,0"/>
                  </StackPanel>
                  <TextBlock Style="{StaticResource Muted}" Margin="0,12,0,0" Text="Os ícones dos apps vêm dos sites oficiais e ficam guardados nessa pasta. App sem ícone aparece com a inicial."/>
                </StackPanel>
              </Border>
              <TextBlock x:Name="txtSub" FontSize="11.5" Foreground="#A1A1AA" Margin="0,18,0,0"/>
            </StackPanel>
          </ScrollViewer>
        </Grid>

        <!-- barra de ação -->
        <Border Grid.Row="3" BorderBrush="#C5C2B2" BorderThickness="0,1,0,0" Padding="28,9,16,9" Background="{StaticResource ToolbarBrush}">
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <StackPanel VerticalAlignment="Center">
              <TextBlock x:Name="txtSummary" FontSize="12.5" FontWeight="Bold" Foreground="#000000" Text="Nada marcado ainda"/>
              <TextBlock x:Name="txtStatus" FontSize="12" Foreground="#4D4D4D" Margin="0,2,0,0" Text="Carregando..." TextTrimming="CharacterEllipsis"/>
            </StackPanel>
            <StackPanel Grid.Column="1" Orientation="Horizontal">
              <TextBlock x:Name="txtTestNote" Text="Modo teste ligado: nada vai ser aplicado" Foreground="#C35A00" FontWeight="Bold" FontSize="12" VerticalAlignment="Center" Margin="0,0,16,0" Visibility="Collapsed"/>
              <Button x:Name="btnCancel" Content="Parar" Visibility="Collapsed"/>
              <Button x:Name="btnApply" Style="{StaticResource Primary}" Margin="8,0,0,0" Padding="22,9">
                <StackPanel Orientation="Horizontal">
                  <TextBlock x:Name="txtApplyIcon" Text="&#xE768;" FontFamily="{StaticResource Icons}" FontStyle="Normal" VerticalAlignment="Center" Margin="0,0,9,0" FontSize="13"/>
                  <TextBlock x:Name="txtApply" Text="Testar"/>
                </StackPanel>
              </Button>
            </StackPanel>
          </Grid>
        </Border>
        <ProgressBar x:Name="pb" Grid.Row="3" Height="4" VerticalAlignment="Top" Maximum="100" Value="0"/>
      </Grid>

      <!-- diálogo -->
      <Grid x:Name="ovl" Background="#40000000" Visibility="Collapsed">
        <Border Width="520" BorderBrush="#0831D9" BorderThickness="3" CornerRadius="7,7,0,0" HorizontalAlignment="Center" VerticalAlignment="Center" Background="#ECE9D8">
          <StackPanel>
            <Border Background="{StaticResource TitleBrush}" CornerRadius="4,4,0,0" Padding="10,5">
              <TextBlock x:Name="ovlTitle" FontFamily="Trebuchet MS" FontSize="13.5" FontWeight="Bold" Foreground="White">
                <TextBlock.Effect><DropShadowEffect ShadowDepth="1" BlurRadius="1" Opacity="0.7" Color="#0A1C5A"/></TextBlock.Effect>
              </TextBlock>
            </Border>
            <StackPanel Margin="18,14,18,16">
            <TextBlock x:Name="ovlBody" TextWrapping="Wrap" Foreground="#000000" FontSize="12.5" LineHeight="19"/>
            <TextBox x:Name="ovlInput" Margin="0,14,0,0" Visibility="Collapsed" FontFamily="{StaticResource Mono}" FontSize="11.5"/>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
              <Button x:Name="ovlOk" Content="Confirmar" FontWeight="Bold"/>
              <Button x:Name="ovlCancel" Content="Voltar" Margin="8,0,0,0"/>
            </StackPanel>
            </StackPanel>
          </StackPanel>
        </Border>
      </Grid>
    </Grid>
  </Border>
</Window>
'@

# ------------------------------------------------------------ runspaces --

function New-FriasRunspacePS {
    # PowerShell + runspace com todas as funções *-Frias* desta sessão
    $iss = [System.Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    Get-ChildItem function: | Where-Object { $_.Name -like '*-Frias*' -or $_.Name -eq 'T' } | ForEach-Object {
        $iss.Commands.Add((New-Object System.Management.Automation.Runspaces.SessionStateFunctionEntry($_.Name, $_.Definition)))
    }
    $rs = [runspacefactory]::CreateRunspace($iss)
    $rs.ApartmentState = 'STA'; $rs.ThreadOptions = 'ReuseThread'
    $rs.Open()
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    return $ps
}

function New-FriasWorker {
    param([string]$Job, $Arg, [scriptblock]$OnDone)
    $ui = $global:FriasUi
    if ($ui.Busy) { Show-FriasDialog 'Só um instante' 'Ainda tem uma tarefa rodando. Assim que ela acabar, você continua.' -InfoOnly; return }
    $ui.Busy = $true
    $ui.OnDone = $OnDone
    $sync = $ui.Sync
    $sync.Done = $false; $sync.Cancel = $false; $sync.Result = $null; $sync.Error = $null
    $sync.ProgressDone = 0; $sync.ProgressTotal = 0; $sync.ProgressText = ''
    $sync.Items = [hashtable]::Synchronized(@{}); $sync.Steps = [hashtable]::Synchronized(@{}); $sync.NeedsRestart = $false; $sync.RestartWhy = @()

    $ctx = $global:FriasCtx.Clone()
    $ctx.Sync = $sync
    $ctx.DryRun = [bool]$ui.W.chkDryRun.IsChecked
    $ctx.Journal = $null

    $ps = New-FriasRunspacePS
    [void]$ps.AddScript({
            param($ctx, $job, $arg)
            $global:FriasCtx = $ctx
            $ErrorActionPreference = 'Stop'
            try {
                Initialize-FriasState
                $ctx.Sync.Result = switch ($job) {
                    'scan' {
                        $tw = @{}; foreach ($t in Get-FriasTweaks) { $tw[$t.Id] = (Test-FriasTweak $t) }
                        $wsl = Join-Path $env:USERPROFILE '.wslconfig'
                        @{
                            Installed   = @(Get-FriasInstalledApps)
                            Choco       = @(Get-FriasChocoInstalled)
                            HasChoco    = [bool](Get-FriasChocoExe)
                            HasWinget   = [bool](Get-Command winget.exe -ErrorAction SilentlyContinue)
                            Appx        = @(Get-FriasInstalledAppx | ForEach-Object Name)
                            Startup     = @($st = @(Get-FriasStartupItems); $st)
                            StartupRam  = (Get-FriasStartupRam $st)
                            LastCompare = (Get-FriasLastCompare)
                            DevDetected = @(Get-FriasDevDetected)
                            Gpu         = (Get-FriasMainGpu)
                            Tweaks      = $tw
                            Journals    = @(Get-FriasJournals)
                            Docker      = @(Get-FriasDockerDisks)
                            DefSuggest  = @(Get-FriasDefenderSuggestions)
                            WslCurrent  = $(if (Test-Path $wsl) { Get-Content $wsl -Raw } else { '(não existe: o WSL usa até 50% da RAM)' })
                            WslDefault  = (Get-FriasWslConfigDefault)
                            Snapshot    = (Get-FriasSnapshot)
                            Focus       = (Get-FriasFocusState)
                            PostReport  = (Get-FriasPostRebootReport)
                            PostPending = (Get-FriasPostRebootPending)
                        }
                    }
                    'plan'     { Invoke-FriasPlan -Plan $arg.Plan -ContinueWithoutRestorePoint:$arg.NoRestore }
                    'install'  { Install-FriasApps -Ids $arg.Ids -Manager $arg.Manager; $null }
                    'update-apps'    { Update-FriasApps -Ids $arg; $null }
                    'uninstall-apps' { Uninstall-FriasApps -Ids $arg; $null }
                    'fix'      { Invoke-FriasFix -Id $arg; $null }
                    'feature'  { Set-FriasWindowsFeature -Id $arg.Id -Enable $arg.Enable; $null }
                    'updates'  { Set-FriasUpdatePolicy -Mode $arg; $null }
                    'dns'      { Set-FriasDns -Provider $arg; $null }
                    'upgrade'  { Update-FriasAllApps -Manager $arg; $null }
                    'undo'     { foreach ($id in $arg) { Undo-FriasJournal -Id $id }; $null }
                    'measure'  { @(Measure-FriasCleanup -Ids $arg) }
                    'compare'  {
                        $now = Get-FriasSnapshot; $base = Get-FriasBaseline
                        if ($base) { @{ Text = (Format-FriasCompare $base $now 'Estado guardado x agora'); Data = @{ Before = $base; After = $now; Title = 'Estado guardado x agora' } } }
                        else { Save-FriasBaseline $now; @{ Text = (T 'Não tinha nada guardado para comparar, então guardei o estado de agora ({0}). Compare de novo depois de aplicar ou reiniciar.') -f $now.Taken } }
                    }
                    'diag'       { @(Get-FriasDiagnostics) }
                    'focus-on'   { Start-FriasFocus -Options $arg; (Get-FriasFocusState) }
                    'focus-off'  { Stop-FriasFocus; (Get-FriasFocusState) }
                    'postreboot' { Register-FriasPostRebootMeasure; (Get-FriasPostRebootPending) }
                    'baseline' { $s = Get-FriasSnapshot; Save-FriasBaseline $s; (T 'Guardado: {0}. RAM em uso {1} GB, {2} apps abrindo com o Windows.') -f $s.Taken, $s.RamUsedGB, $s.StartupEnabled }
                }
            } catch {
                $ctx.Sync.Error = "$($_.Exception.Message)"
                Write-FriasLog "Erro: $($_.Exception.Message)" error
            } finally { $ctx.Sync.Done = $true }
        }).AddArgument($ctx).AddArgument($Job).AddArgument($Arg)
    $ui.Handle = $ps.BeginInvoke()
    $ui.PS = $ps
    $ui.W.btnCancel.Visibility = 'Visible'
    $ui.W.btnApply.IsEnabled = $false
}

function Complete-FriasWorker {
    $ui = $global:FriasUi
    try { $ui.PS.EndInvoke($ui.Handle) | Out-Null } catch { }
    try { $rs = $ui.PS.Runspace; $ui.PS.Dispose(); $rs.Close(); $rs.Dispose() } catch { }
    $ui.Busy = $false
    $ui.W.btnCancel.Visibility = 'Collapsed'
    $ui.W.btnApply.IsEnabled = $true
    $ui.W.pb.Value = 0
    $ui.W.txtStatus.Text = $(if ($ui.Sync.Error) { (T 'Erro: {0}') -f $ui.Sync.Error } elseif ($ui.Sync.Cancel) { T 'Cancelado.' } else { T 'Pronto.' })
    $cb = $ui.OnDone; $ui.OnDone = $null
    if ($cb) { & $cb $ui.Sync.Result }
}

function Start-FriasIconLoader {
    $ui = $global:FriasUi
    $ctx = $global:FriasCtx.Clone(); $ctx.Sync = $null
    $ps = New-FriasRunspacePS
    [void]$ps.AddScript({ param($ctx, $done) $global:FriasCtx = $ctx; try { Save-FriasAppIcons -Done $done } catch { } }).AddArgument($ctx).AddArgument($ui.IconDone)
    $ui.IconPS = $ps
    $ui.IconHandle = $ps.BeginInvoke()
}

# ------------------------------------------------------------- diálogo --

function Show-FriasDialog {
    param([string]$Title, [string]$Body, [scriptblock]$OnOk, [string]$OkText = 'Confirmar', [switch]$InfoOnly, [switch]$WithInput)
    $ui = $global:FriasUi
    $ui.W.ovlTitle.Text = Convert-FriasText $Title
    $ui.W.ovlBody.Text = (($Body -split "`r?`n") | ForEach-Object { Convert-FriasText $_ }) -join "`n"
    $ui.W.ovlOk.Content = $(if ($InfoOnly) { T 'Entendi' } else { T $OkText })
    $ui.W.ovlCancel.Visibility = $(if ($InfoOnly) { 'Collapsed' } else { 'Visible' })
    $ui.DialogOk = $OnOk
    $ui.W.ovlInput.Text = ''
    $ui.W.ovlInput.Visibility = $(if ($WithInput) { 'Visible' } else { 'Collapsed' })
    $ui.W.ovl.Visibility = 'Visible'
    if ($WithInput) { [void]$ui.W.ovlInput.Focus() }
}

# ------------------------------------------------------------ elementos --

function ConvertTo-FriasBrush([string]$c) { (New-Object System.Windows.Media.BrushConverter).ConvertFromString($c) }

function New-FriasText([string]$Text, [string]$Color = '#71717A', [double]$Size = 12.5, [string]$Weight = 'Normal') {
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = Convert-FriasText $Text; $t.FontSize = $Size; $t.TextWrapping = 'Wrap'
    $t.Foreground = ConvertTo-FriasBrush $Color
    $t.FontWeight = $Weight
    return $t
}

function New-FriasChip([string]$Text, [string]$Color) {
    $b = New-Object System.Windows.Controls.Border
    $b.CornerRadius = 5; $b.Padding = '7,1,7,2'; $b.Margin = '8,0,0,0'; $b.VerticalAlignment = 'Center'
    $b.Background = ConvertTo-FriasBrush ('#22' + $Color.TrimStart('#'))
    $t = New-FriasText $Text $Color 10.5 'SemiBold'; $t.TextWrapping = 'NoWrap'
    $b.Child = $t
    return $b
}

function New-FriasDivider {
    $d = New-Object System.Windows.Controls.Border
    $d.Height = 1; $d.Background = ConvertTo-FriasBrush '#EFEFF1'
    return $d
}

function New-FriasCardBorder {
    $b = New-Object System.Windows.Controls.Border
    $b.Style = $global:FriasUi.Win.FindResource('Card')
    return $b
}

function Get-FriasAvatarColor([string]$Name) {
    $pal = '#3B82F6', '#8B5CF6', '#EC4899', '#F97316', '#10B981', '#06B6D4', '#CA8A04', '#DC2626'
    $h = 0; foreach ($ch in $Name.ToCharArray()) { $h = ($h * 31 + [int]$ch) % 1000003 }
    return $pal[$h % $pal.Count]
}

function Set-FriasTileIcon([string]$Id, [string]$Path) {
    $t = $global:FriasUi.AppTiles[$Id]
    if (-not $t -or -not (Test-Path $Path)) { return }
    try {
        $bmp = New-Object System.Windows.Media.Imaging.BitmapImage
        $bmp.BeginInit(); $bmp.CacheOption = 'OnLoad'; $bmp.DecodePixelWidth = 64; $bmp.UriSource = [uri]$Path; $bmp.EndInit()
        $t.Img.Source = $bmp
        $t.Img.Visibility = 'Visible'; $t.Letter.Visibility = 'Collapsed'
        $t.IconBox.Background = ConvertTo-FriasBrush '#00000000'
    } catch { }
}

# ----------------------------------------------------------- montagem ----

function Build-FriasPresets {
    $ui = $global:FriasUi
    $ui.W.wpPresets.Children.Clear(); $ui.PresetButtons = @{}
    $defs = @(
        @{ Key = 'essencial'; Icon = 'computer'; Title = 'Uso geral'; Desc = 'O básico que todo PC merece: sem propaganda, sem telemetria e sem app inútil.' }
        @{ Key = 'gamer'; Icon = 'input-gaming'; Title = 'Jogos'; Desc = 'O básico mais Steam, Epic, Discord, o driver da sua placa de vídeo, as bibliotecas que jogo pede e ajustes para rodar liso.' }
        @{ Key = 'criador'; Icon = 'camera-video'; Title = 'Criação de conteúdo'; Desc = 'O básico mais OBS, Audacity, HandBrake, GIMP e Figma.' }
        @{ Key = 'dev'; Icon = 'utilities-terminal'; Title = 'Programação'; Desc = 'O básico mais Git, VS Code e terminal. Depois você escolhe suas linguagens em Pra dev.' }
        @{ Key = ''; Icon = 'document-new'; Title = 'Do zero'; Desc = 'Nada marcado. Você escolhe tudo na mão.' }
    )
    foreach ($d in $defs) {
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $ui.Win.FindResource('PresetCard'); $rb.Tag = $d.Key
        $row = New-Object System.Windows.Controls.DockPanel
        $ic = New-FriasIconImage $d.Icon 32; $ic.Margin = '0,0,12,0'; $ic.VerticalAlignment = 'Center'
        [System.Windows.Controls.DockPanel]::SetDock($ic, 'Left'); [void]$row.Children.Add($ic)
        $sp = New-Object System.Windows.Controls.StackPanel; $sp.VerticalAlignment = 'Center'
        $tt = New-FriasText $d.Title '#003399' 14.5 'Bold'; $tt.FontFamily = 'Trebuchet MS'
        [void]$sp.Children.Add($tt)
        $dd = New-FriasText $d.Desc '#4D4D4D' 12.5; $dd.Margin = '0,2,0,0'
        [void]$sp.Children.Add($dd)
        [void]$row.Children.Add($sp)
        $rb.Content = $row
        $rb.Add_Checked({
                param($s)
                $ui = $global:FriasUi
                if ($ui.Loading) { return }
                $key = "$($s.Tag)"
                if ($key) { Set-FriasUiProfile (Get-FriasPreset $key); $ui.ProfileName = $key }
                else {
                    $p = New-FriasEmptyProfile
                    if ($ui.Scan) { $p.dev.wslconfig = $ui.Scan.WslDefault; $p.dev.wslconfig.enabled = $false }
                    Set-FriasUiProfile $p; $ui.ProfileName = 'Personalizado'
                }
                $ui.W.txtStatus.Text = $(if ($key -eq 'dev') { T 'Pronto. Agora escolha suas linguagens em Pra dev.' } else { (T 'Pronto, já marquei as opções. Dê uma olhada nas telas e clique em {0}.') -f $ui.W.txtApply.Text })
                if ($key -eq 'dev' -and $ui.Scan) { Update-FriasStacksFound $ui.Scan.DevDetected }
            })
        [void]$ui.W.wpPresets.Children.Add($rb)
        $ui.PresetButtons[$d.Key] = $rb
    }
}

function Build-FriasTweaksTab([hashtable]$States) {
    $ui = $global:FriasUi
    $keep = @{}; foreach ($k in @($ui.TweakChecks.Keys)) { $keep[$k] = [bool]$ui.TweakChecks[$k].IsChecked }
    $ui.W.spTweaks.Children.Clear(); $ui.TweakChecks = @{}; $ui.TweakCards = @{}
    $levels = [ordered]@{
        'Seguro'    = @('#16A34A', 'Seguros', 'Não atrapalham nada. Dá para ligar em qualquer PC.')
        'Avançado'  = @('#D97706', 'Avançados', 'Mexem em serviços e regras do Windows. Leia antes de ligar.')
        'Agressivo' = @('#DC2626', 'Agressivos', 'Desligam coisas que alguém pode usar. Só ligue se tem certeza de que não precisa.')
    }
    foreach ($lv in $levels.Keys) {
        $card = New-Object System.Windows.Controls.StackPanel; $card.Margin = '0,24,0,0'
        $sp = $card
        $head = New-Object System.Windows.Controls.StackPanel; $head.Orientation = 'Horizontal'
        $dot = New-Object System.Windows.Shapes.Ellipse; $dot.Width = 7; $dot.Height = 7; $dot.Fill = ConvertTo-FriasBrush $levels[$lv][0]; $dot.Margin = '0,0,9,0'; $dot.VerticalAlignment = 'Center'
        [void]$head.Children.Add($dot)
        [void]$head.Children.Add((New-FriasText $levels[$lv][1] '#09090B' 14 'SemiBold'))
        [void]$sp.Children.Add($head)
        $hd = New-FriasText $levels[$lv][2] '#71717A' 12.5; $hd.Margin = '16,2,0,8'
        [void]$sp.Children.Add($hd)
        $grid2 = New-Object System.Windows.Controls.Primitives.UniformGrid; $grid2.Columns = 2
        [void]$sp.Children.Add($grid2)
        foreach ($t in (Get-FriasTweaks | Where-Object { $_.Level -eq $lv -and -not $_.Hidden })) {
            $cell = New-Object System.Windows.Controls.Border
            $cell.BorderBrush = ConvertTo-FriasBrush '#EFEFF1'; $cell.BorderThickness = '0,1,0,0'; $cell.Margin = '0,0,40,0'
            [void]$grid2.Children.Add($cell)
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Style = $ui.Win.FindResource('Switch'); $cb.Tag = $t.Id; $cb.Margin = '0,12'
            $content = New-Object System.Windows.Controls.StackPanel
            $title = New-Object System.Windows.Controls.WrapPanel
            [void]$title.Children.Add((New-FriasText $t.Name '#18181B' 13.5 'SemiBold'))
            $impColor = @{ 'alto' = '#16A34A'; 'médio' = '#2563EB'; 'baixo' = '#71717A'; 'conforto' = '#9333EA' }[$t.Impact]
            $impText = @{ 'alto' = 'faz diferença'; 'médio' = 'ajuda um pouco'; 'baixo' = 'efeito pequeno'; 'conforto' = 'mais conforto' }[$t.Impact]
            if ($impText) { [void]$title.Children.Add((New-FriasChip $impText $impColor)) }
            if ($t.Risk) { [void]$title.Children.Add((New-FriasChip 'risco' '#DC2626')) }
            if ($States -and $States[$t.Id]) { [void]$title.Children.Add((New-FriasChip 'já está assim' '#16A34A')) }
            [void]$content.Children.Add($title)
            $d = New-FriasText $t.Desc '#71717A' 12.5; $d.Margin = '0,3,0,0'
            [void]$content.Children.Add($d)
            $extra = @()
            if ($t.ImpactNote) { $extra += Convert-FriasText $t.ImpactNote }
            if ($t.Restart) { $extra += Convert-FriasText $t.Restart }
            if ($t.Admin -and -not $global:FriasCtx.IsAdmin) { $extra += T 'precisa abrir como admin' }
            if ($extra) { $n = New-FriasText ($extra -join '  ·  ') $(if ($t.Risk) { '#B91C1C' } else { '#A1A1AA' }) 12; $n.Margin = '0,3,0,0'; [void]$content.Children.Add($n) }
            $cb.Content = $content
            if ($keep.ContainsKey($t.Id)) { $cb.IsChecked = $keep[$t.Id] }
            $cell.Child = $cb
            $ui.TweakChecks[$t.Id] = $cb
        }
        [void]$ui.W.spTweaks.Children.Add($card)
        $ui.TweakCards[$lv] = $card
    }
    Update-FriasTweakFilter
}

function Update-FriasTweakFilter {
    $ui = $global:FriasUi
    $sel = if ($ui.W.rbLvSafe.IsChecked) { 'Seguro' } elseif ($ui.W.rbLvAdv.IsChecked) { 'Avançado' } elseif ($ui.W.rbLvAgg.IsChecked) { 'Agressivo' } else { $null }
    foreach ($k in $ui.TweakCards.Keys) { $ui.TweakCards[$k].Visibility = $(if (-not $sel -or $sel -eq $k) { 'Visible' } else { 'Collapsed' }) }
}

function New-FriasSmallCheck([string]$Text, [string]$Tag, [string]$Note) {
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Style = $global:FriasUi.Win.FindResource('Check'); $cb.Tag = $Tag; $cb.Width = 260; $cb.ToolTip = $Tag
    $sp = New-Object System.Windows.Controls.StackPanel; $sp.Orientation = 'Horizontal'
    $t = New-FriasText $Text '#27272A' 12.5; $t.TextWrapping = 'NoWrap'; $t.TextTrimming = 'CharacterEllipsis'; $t.MaxWidth = 200
    [void]$sp.Children.Add($t)
    if ($Note) { $n = New-FriasText $Note '#A1A1AA' 11; $n.Margin = '6,0,0,0'; $n.VerticalAlignment = 'Center'; [void]$sp.Children.Add($n) }
    $cb.Content = $sp
    return $cb
}

function Build-FriasBloatTab([string[]]$Appx) {
    $ui = $global:FriasUi
    $keep = @{}; foreach ($k in @($ui.BloatChecks.Keys)) { $keep[$k] = [bool]$ui.BloatChecks[$k].IsChecked }
    $ui.W.wpBloat.Children.Clear(); $ui.W.wpBloatOther.Children.Clear(); $ui.BloatChecks = @{}
    $never = Get-FriasNeverRemoveFromUi
    $known = @(Get-FriasBloatCatalog)
    $rows = foreach ($b in $known) { [pscustomobject]@{ B = $b; Inst = (@($Appx | Where-Object { $_ -like $b.Pattern }).Count -gt 0) } }
    foreach ($r in ($rows | Sort-Object @{ e = { -not $_.Inst } }, @{ e = { $_.B.Name } })) {
        $b = $r.B; $installed = $r.Inst
        $cb = New-FriasSmallCheck $b.Name $b.Pattern $(if (-not $installed) { 'não instalado' })
        # não instalado = nada para remover: esmaece e trava o clique (a seleção já ignora desabilitados)
        if (-not $installed) { $cb.Opacity = 0.55; $cb.IsEnabled = $false }
        if ($keep.ContainsKey($b.Pattern)) { $cb.IsChecked = $keep[$b.Pattern] }
        [void]$ui.W.wpBloat.Children.Add($cb)
        $ui.BloatChecks[$b.Pattern] = $cb
    }
    foreach ($name in ($Appx | Sort-Object -Unique)) {
        if (@($known | Where-Object { $name -like $_.Pattern }).Count) { continue }
        if (Test-FriasNeverRemove $name $never) { continue }
        $cb = New-FriasSmallCheck $name $name $null
        if ($keep.ContainsKey($name)) { $cb.IsChecked = $keep[$name] }
        [void]$ui.W.wpBloatOther.Children.Add($cb)
        $ui.BloatChecks[$name] = $cb
    }
}

function Get-FriasNeverRemoveFromUi {
    @($global:FriasUi.W.txtNeverRemove.Text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# Inicialização: switch LIGADO = abre com o Windows. Desligar = entra no perfil.
function Build-FriasStartupTab($Items) {
    $ui = $global:FriasUi
    $keep = @{}; foreach ($k in @($ui.StartupChecks.Keys)) { $keep[$k] = [bool]$ui.StartupChecks[$k].IsChecked }
    $ui.W.spStartup.Children.Clear(); $ui.StartupChecks = @{}
    if (-not $Items) { $e = New-FriasText 'Nenhum app de inicialização encontrado.'; $e.Margin = '0,12'; [void]$ui.W.spStartup.Children.Add($e); return }
    $first = $true
    foreach ($it in ($Items | Sort-Object @{ e = { -not $_.Enabled } }, Name)) {
        if (-not $first) { [void]$ui.W.spStartup.Children.Add((New-FriasDivider)) }; $first = $false
        $key = "$($it.Scope)|$($it.Name)"
        $protected = Test-FriasStartupProtected $it.Name
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Switch'); $cb.Tag = $it.Name; $cb.Margin = '0,12'
        $cb.IsChecked = [bool]$it.Enabled
        $cb.IsEnabled = [bool]$it.Enabled -and -not $protected
        $content = New-Object System.Windows.Controls.StackPanel
        $title = New-Object System.Windows.Controls.WrapPanel
        [void]$title.Children.Add((New-FriasText $it.Name '#18181B' 13.5 'SemiBold'))
        $cb.ToolTip = "$(Convert-FriasText $it.Scope)`n$($it.Command)"
        if ($protected) { [void]$title.Children.Add((New-FriasChip 'protegido' '#16A34A')) }
        if (-not $it.Enabled) { [void]$title.Children.Add((New-FriasChip 'já não abre' '#71717A')) }
        [void]$content.Children.Add($title)
        $d = New-FriasText $it.Command '#A1A1AA' 11.5; $d.TextWrapping = 'NoWrap'; $d.TextTrimming = 'CharacterEllipsis'; $d.Margin = '0,4,0,0'; $d.ToolTip = $it.Command
        [void]$content.Children.Add($d)
        $cb.Content = $content
        $cb.Add_Unchecked({ param($s) $global:FriasUi.W.txtStatus.Text = (T '{0} não vai mais abrir com o Windows depois que você aplicar.') -f $s.Tag })
        if ($keep.ContainsKey($key) -and $cb.IsEnabled) { $cb.IsChecked = $keep[$key] }
        [void]$ui.W.spStartup.Children.Add($cb)
        $ui.StartupChecks[$key] = $cb
    }
}

function Build-FriasCleanupTab {
    $ui = $global:FriasUi
    $ui.W.spCleanup.Children.Clear(); $ui.CleanupChecks = @{}; $ui.CleanupSizes = @{}; $ui.CleanupGB = @{}; $ui.CleanupRows = @{}; $ui.DiskSig = $null
    # limpezas das linguagens primeiro, depois as gerais
    $all = @(Get-FriasCleanupCatalog)
    $ui.CleanupCatalog = @($all | Where-Object { @($_.Stack).Count }) + @($all | Where-Object { -not @($_.Stack).Count })
    foreach ($c in $ui.CleanupCatalog) {
        $row = New-Object System.Windows.Controls.Border
        $row.BorderBrush = ConvertTo-FriasBrush '#EFEFF1'; $row.BorderThickness = '0,0,0,1'
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Switch'); $cb.Tag = $c.Id; $cb.Margin = '0,10'
        $wp = New-Object System.Windows.Controls.WrapPanel
        [void]$wp.Children.Add((New-FriasText $c.Name '#27272A' 13))
        if ($c.Admin) { [void]$wp.Children.Add((New-FriasChip 'admin' '#52525B')) }
        $size = New-FriasText '' '#2563EB' 12 'SemiBold'; $size.Margin = '10,0,0,0'; $size.VerticalAlignment = 'Center'
        [void]$wp.Children.Add($size)
        $cb.Content = $wp
        $cb.Add_Click({ Update-FriasCleanupVisibility })
        $row.Child = $cb
        [void]$ui.W.spCleanup.Children.Add($row)
        $ui.CleanupChecks[$c.Id] = $cb
        $ui.CleanupSizes[$c.Id] = $size
        $ui.CleanupRows[$c.Id] = $row
    }
    Update-FriasCleanupVisibility
}

# ----------------------------------------------------------- linguagens --

function Get-FriasSelectedStacks { $sc = $global:FriasUi.StackChecks; if (-not $sc) { return @() }; @($sc.Keys | Where-Object { $sc[$_].IsChecked }) }

# Limpeza de linguagem só aparece se a linguagem foi escolhida (ou se já está marcada)
function Update-FriasCleanupVisibility {
    $ui = $global:FriasUi
    if (-not $ui.CleanupRows) { return }
    $sel = Get-FriasSelectedStacks
    foreach ($c in $ui.CleanupCatalog) {
        $show = (-not @($c.Stack).Count) -or @($c.Stack | Where-Object { $sel -contains $_ }).Count -or $ui.CleanupChecks[$c.Id].IsChecked
        $ui.CleanupRows[$c.Id].Visibility = $(if ($show) { 'Visible' } else { 'Collapsed' })
    }
    $ui.DiskSig = $null
}

function Build-FriasDevStacks {
    $ui = $global:FriasUi
    $ui.W.wpStacks.Children.Clear(); $ui.StackChecks = @{}
    $ui.DevStacks = @(Get-FriasDevStacks)
    foreach ($s in $ui.DevStacks) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Pill'); $cb.Tag = $s.Id; $cb.Content = $s.Name
        $cb.ToolTip = (@($s.Apps | ForEach-Object { if ($ui.AppCatalog[$_]) { $ui.AppCatalog[$_].Name } }) -join ', ')
        # Click só dispara quando a pessoa clica (não quando um perfil é carregado)
        $cb.Add_Click({ param($x) Set-FriasStackSelection "$($x.Tag)" ([bool]$x.IsChecked) })
        [void]$ui.W.wpStacks.Children.Add($cb)
        $ui.StackChecks[$s.Id] = $cb
    }
}

function Set-FriasStackSelection([string]$Id, [bool]$On) {
    $ui = $global:FriasUi
    $st = $ui.DevStacks | Where-Object Id -eq $Id
    if (-not $st) { return }
    $others = @($ui.DevStacks | Where-Object { $_.Id -ne $Id -and $ui.StackChecks[$_.Id].IsChecked })
    $otherApps = @($others | ForEach-Object { $_.Apps })
    $otherFolders = @($others | ForEach-Object { $_.Folders })
    $n = 0
    foreach ($a in $st.Apps) {
        $cb = $ui.AppChecks[$a]; if (-not $cb) { continue }
        if ($On) { if (-not $ui.AppTiles[$a].Installed) { $cb.IsChecked = $true; $n++ } }
        elseif ($otherApps -notcontains $a) { $cb.IsChecked = $false }
    }
    # limpezas leves entram sozinhas; as que obrigam a baixar tudo de novo ficam para a pessoa marcar
    $light = 'npm', 'pnpm', 'yarn', 'pip', 'uv', 'go-build', 'composer'
    foreach ($c in ($ui.CleanupCatalog | Where-Object { @($_.Stack) -contains $Id })) {
        $shared = @($c.Stack | Where-Object { $_ -ne $Id -and $ui.StackChecks[$_].IsChecked }).Count
        if ($On -and $light -contains $c.Id) { $ui.CleanupChecks[$c.Id].IsChecked = $true }
        elseif (-not $On -and -not $shared) { $ui.CleanupChecks[$c.Id].IsChecked = $false }
    }
    foreach ($p in $st.Folders) {
        if ($On) { if ((Test-Path $p) -and -not ($ui.W.lbExcl.Items -contains $p)) { [void]$ui.W.lbExcl.Items.Add($p) } }
        elseif ($otherFolders -notcontains $p) { $ui.W.lbExcl.Items.Remove($p) }
    }
    Update-FriasCleanupVisibility
    if ($ui.Scan) { Update-FriasStacksFound $ui.Scan.DevDetected }
    $ui.W.txtStatus.Text = $(if ($On) { if ($n) { (T '{0}: {1} app(s) marcado(s) em Apps, mais a limpeza do cache.') -f $st.Name, $n } else { (T '{0}: o que precisa já está instalado. Limpeza do cache marcada.') -f $st.Name } } else { (T '{0} desmarcado.') -f $st.Name })
}

function Update-FriasStacksFound($Detected) {
    $ui = $global:FriasUi
    $ui.StacksFound = @($Detected | Where-Object { $ui.StackChecks[$_] -and -not $ui.StackChecks[$_].IsChecked })
    if (-not $ui.StacksFound) { $ui.W.spStacksFound.Visibility = 'Collapsed'; return }
    $names = @($ui.StacksFound | ForEach-Object { $id = $_; ($ui.DevStacks | Where-Object Id -eq $id).Name })
    $ui.W.txtStacksFound.Text = (T 'Já tem nesse PC: {0}.') -f ($names -join ', ')
    $ui.W.spStacksFound.Visibility = 'Visible'
}
function Build-FriasUndoTab($Journals) {
    $ui = $global:FriasUi
    $ui.W.spUndo.Children.Clear(); $ui.UndoChecks = @{}
    if (-not $Journals) {
        $e = New-FriasText 'Nada para desfazer. Quando você aplicar alguma coisa, ela aparece aqui.' '#71717A' 13; $e.Margin = '0,10'
        [void]$ui.W.spUndo.Children.Add($e); return
    }
    $first = $true
    foreach ($j in $Journals) {
        if (-not $first) { [void]$ui.W.spUndo.Children.Add((New-FriasDivider)) }; $first = $false
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Check'); $cb.Tag = $j.Id; $cb.Margin = '0,10'
        $sp = New-Object System.Windows.Controls.StackPanel
        [void]$sp.Children.Add((New-FriasText $j.Title '#18181B' 13 'SemiBold'))
        [void]$sp.Children.Add((New-FriasText ((T '{0} mudança(s) · aplicado em {1}') -f $j.Count, ($j.Applied -replace 'T', ' ')) '#71717A' 11.5))
        $cb.Content = $sp
        [void]$ui.W.spUndo.Children.Add($cb)
        $ui.UndoChecks[$j.Id] = $cb
    }
}

# ---------------------------------------------------- perfil <-> controles --

function Set-FriasUiProfile($p) {
    $ui = $global:FriasUi
    foreach ($k in $ui.AppChecks.Keys) { $ui.AppChecks[$k].IsChecked = (@($p.apps) -contains $k) }
    foreach ($k in $ui.TweakChecks.Keys) { $ui.TweakChecks[$k].IsChecked = (@($p.tweaks) -contains $k) }
    foreach ($k in $ui.BloatChecks.Keys) { $ui.BloatChecks[$k].IsChecked = (@($p.bloat.remove) -contains $k) }
    foreach ($cb in $ui.StartupChecks.Values) { if ($cb.IsEnabled) { $cb.IsChecked = -not (@($p.startup.disable) -contains $cb.Tag) } }
    foreach ($k in $ui.CleanupChecks.Keys) { $ui.CleanupChecks[$k].IsChecked = (@($p.dev.cleanup) -contains $k) }
    foreach ($k in $ui.StackChecks.Keys) { $ui.StackChecks[$k].IsChecked = (@($p.dev.stacks) -contains $k) }
    Update-FriasCleanupVisibility
    $ui.W.txtNeverRemove.Text = (@($p.bloat.neverRemove) -join "`r`n")
    $ui.W.chkDeprovision.IsChecked = [bool]$p.bloat.deprovision
    switch ("$($p.packageManager)") { 'winget' { $ui.W.rbMgrWinget.IsChecked = $true } 'choco' { $ui.W.rbMgrChoco.IsChecked = $true } default { $ui.W.rbMgrAuto.IsChecked = $true } }
    $w = $p.dev.wslconfig
    if (-not $w) { $w = $ui.WslDefault; $ui.W.chkWsl.IsChecked = $false } else { $ui.W.chkWsl.IsChecked = [bool]$w.enabled }
    if ($w) {
        $ui.W.txtWslMem.Text = "$($w.memoryGB)"; $ui.W.txtWslCpu.Text = "$($w.processors)"
        $ui.W.txtWslSwap.Text = "$($w.swapGB)"; $ui.W.txtWslIdle.Text = "$($w.vmIdleTimeoutSec)"
        switch ("$($w.autoMemoryReclaim)") { 'gradual' { $ui.W.rbReclaimGradual.IsChecked = $true } 'disabled' { $ui.W.rbReclaimOff.IsChecked = $true } default { $ui.W.rbReclaimDrop.IsChecked = $true } }
        $ui.W.chkWslSparse.IsChecked = [bool]$w.sparseVhd; $ui.W.chkWslShutdown.IsChecked = [bool]$w.shutdownWsl
    }
    $ui.W.lbExcl.Items.Clear()
    foreach ($e in @($p.dev.defenderExclusions)) { if ($e) { [void]$ui.W.lbExcl.Items.Add($e) } }
    $ui.W.chkCompact.IsChecked = [bool]$p.dev.compactVhdx
    $sy = $p.system
    if ($sy) {
        $ui.W.chkWU.IsChecked = [bool]$sy.windowsUpdate; $ui.W.chkClock.IsChecked = [bool]$sy.clock; $ui.W.chkAbnt2.IsChecked = [bool]$sy.abnt2
        $ui.W.txtPcName.Text = "$($sy.pcName)"
        switch ("$($sy.theme)") { 'dark' { $ui.W.rbThemeDark.IsChecked = $true } 'light' { $ui.W.rbThemeLight.IsChecked = $true } default { $ui.W.rbThemeKeep.IsChecked = $true } }
    }
}

function Get-FriasUiProfile {
    $ui = $global:FriasUi
    $p = New-FriasEmptyProfile
    $p.name = $(if ($ui.ProfileName) { $ui.ProfileName } else { 'Personalizado' })
    $sel = { param($h) @($h.Values | Where-Object { $_.IsChecked -and $_.IsEnabled } | ForEach-Object { "$($_.Tag)" } | Select-Object -Unique) }
    $p.apps = & $sel $ui.AppChecks
    $p.packageManager = $(if ($ui.W.rbMgrWinget.IsChecked) { 'winget' } elseif ($ui.W.rbMgrChoco.IsChecked) { 'choco' } else { 'auto' })
    $p.tweaks = & $sel $ui.TweakChecks
    $p.bloat.remove = & $sel $ui.BloatChecks
    $p.bloat.neverRemove = @(Get-FriasNeverRemoveFromUi)
    $p.bloat.deprovision = [bool]$ui.W.chkDeprovision.IsChecked
    $p.startup.disable = @($ui.StartupChecks.Values | Where-Object { $_.IsEnabled -and -not $_.IsChecked } | ForEach-Object { "$($_.Tag)" } | Select-Object -Unique)
    $p.dev.cleanup = & $sel $ui.CleanupChecks
    $p.dev.stacks = @(Get-FriasSelectedStacks)
    $pc = "$($ui.W.txtPcName.Text)".Trim()
    $p.system = [ordered]@{ windowsUpdate = [bool]$ui.W.chkWU.IsChecked; drivers = $true
        pcName = $(if ($pc -and $pc -ne $env:COMPUTERNAME -and (Test-FriasPcName $pc)) { $pc } else { '' })
        abnt2 = [bool]$ui.W.chkAbnt2.IsChecked; clock = [bool]$ui.W.chkClock.IsChecked
        theme = $(if ($ui.W.rbThemeDark.IsChecked) { 'dark' } elseif ($ui.W.rbThemeLight.IsChecked) { 'light' } else { '' }) }
    $p.dev.defenderExclusions = @($ui.W.lbExcl.Items | ForEach-Object { "$_" })
    $p.dev.compactVhdx = [bool]$ui.W.chkCompact.IsChecked
    $num = { param($t, $d) $n = 0; if ([int]::TryParse("$t", [ref]$n) -and $n -ge 0) { $n } else { $d } }
    $p.dev.wslconfig = [ordered]@{
        enabled = [bool]$ui.W.chkWsl.IsChecked
        memoryGB = & $num $ui.W.txtWslMem.Text 8
        processors = & $num $ui.W.txtWslCpu.Text 4
        swapGB = & $num $ui.W.txtWslSwap.Text 4
        autoMemoryReclaim = $(if ($ui.W.rbReclaimGradual.IsChecked) { 'gradual' } elseif ($ui.W.rbReclaimOff.IsChecked) { 'disabled' } else { 'dropCache' })
        sparseVhd = [bool]$ui.W.chkWslSparse.IsChecked
        vmIdleTimeoutSec = & $num $ui.W.txtWslIdle.Text 60
        shutdownWsl = [bool]$ui.W.chkWslShutdown.IsChecked
    }
    return $p
}

function Update-FriasSummary {
    $ui = $global:FriasUi
    $cnt = { param($h) @($h.Values | Where-Object { $_.IsChecked -and $_.IsEnabled }).Count }
    $parts = @()
    $pl = { param($n, $one, $many) (T $(if ($n -eq 1) { $one } else { $many })) -f $n }
    $a = & $cnt $ui.AppChecks; if ($a) { $parts += & $pl $a '{0} app' '{0} apps' }
    $t = & $cnt $ui.TweakChecks; if ($t) { $parts += & $pl $t '{0} ajuste' '{0} ajustes' }
    $b = & $cnt $ui.BloatChecks; if ($b) { $parts += & $pl $b '{0} para remover' '{0} para remover' }
    $s = @($ui.StartupChecks.Values | Where-Object { $_.IsEnabled -and -not $_.IsChecked }).Count; if ($s) { $parts += & $pl $s '{0} a menos na inicialização' '{0} a menos na inicialização' }
    $c = & $cnt $ui.CleanupChecks; if ($c) { $parts += & $pl $c '{0} limpeza' '{0} limpezas' }
    if ($ui.W.chkWsl.IsChecked) { $parts += T 'limite de RAM do WSL' }
    if ($ui.W.chkWU.IsChecked) { $parts = @(T 'Windows Update') + $parts }
    $e = $ui.W.lbExcl.Items.Count; if ($e) { $parts += & $pl $e '{0} pasta fora do antivírus' '{0} pastas fora do antivírus' }
    $ui.W.txtSummary.Text = $(if ($parts) { $parts -join '  ·  ' } else { T 'Nada marcado ainda' })
    $dry = [bool]$ui.W.chkDryRun.IsChecked
    $ui.W.txtApply.Text = $(if ($dry) { T 'Testar' } else { T 'Aplicar' })
    $ui.W.txtApplyIcon.Text = $(if ($dry) { [string][char]0xE768 } else { [string][char]0xE73E })
    $ui.W.txtTestNote.Visibility = $(if ($dry) { 'Visible' } else { 'Collapsed' })
}

# --------------------------------------------------------------- janela ----

function Show-FriasGui {
    param($InitialProfile)
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

    $xml = [xml]$global:FriasXaml
    if ($global:FriasCtx.Lang -eq 'en') {
        # traduz os textos fixos do XAML antes de carregar
        foreach ($node in $xml.SelectNodes('//*')) {
            foreach ($attr in @($node.Attributes)) {
                if ($attr.LocalName -in 'Text', 'Content', 'ToolTip', 'Title') { $attr.Value = T $attr.Value }
            }
        }
    }
    $win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xml))
    # telas pequenas: limita à área de trabalho e centraliza (senão a barra de título sai da tela)
    $wa = [System.Windows.SystemParameters]::WorkArea
    $win.MinWidth = [math]::Min($win.MinWidth, $wa.Width); $win.MinHeight = [math]::Min($win.MinHeight, $wa.Height)
    $win.Width = [math]::Min($win.Width, $wa.Width); $win.Height = [math]::Min($win.Height, $wa.Height)
    $win.WindowStartupLocation = 'Manual'
    $win.Left = $wa.Left + [math]::Max(0, ($wa.Width - $win.Width) / 2); $win.Top = $wa.Top + [math]::Max(0, ($wa.Height - $win.Height) / 2)
    $W = @{}
    $xml.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object {
        $n = $_.Attributes | Where-Object LocalName -eq 'Name' | Select-Object -First 1
        $W[$n.Value] = $win.FindName($n.Value)
    }
    $sync = [hashtable]::Synchronized(@{ Log = New-Object System.Collections.Concurrent.ConcurrentQueue[string]; Done = $false; Cancel = $false })
    $global:FriasUi = @{
        Win = $win; W = $W; Sync = $sync; Busy = $false; Loading = $false
        AppChecks = @{}; AppTiles = @{}; TweakChecks = @{}; TweakCards = @{}; BloatChecks = @{}; StartupChecks = @{}; CleanupChecks = @{}; CleanupSizes = @{}; UndoChecks = @{}; StackChecks = @{}
        IconDone = [hashtable]::Synchronized(@{}); IconApplied = @{}
        WslDefault = $null; Scan = $null; InitialProfile = $InitialProfile; ProfileName = $null; DialogOk = $null
        SideJobs = @{}; SideOut = [hashtable]::Synchronized(@{}); Relaunch = $null; AppCat = ''
    }
    $ui = $global:FriasUi
    $global:FriasCtx.Sync = $sync
    Initialize-FriasState

    $W.txtSub.Text = "v$($global:FriasCtx.Version)$(if (-not $global:FriasCtx.IsAdmin) { ' · ' + (T 'sem admin') })"
    $W.txtStatePath.Text = $global:FriasCtx.StateDir
    $W.chkDryRun.IsChecked = [bool]$global:FriasCtx.DryRun
    $W.txtPcNameHint.Text = (T 'hoje: {0}') -f $env:COMPUTERNAME
    $W.txtPcName.Add_TextChanged({
            $ui = $global:FriasUi; $s = "$($ui.W.txtPcName.Text)".Trim()
            if (-not $s -or $s -eq $env:COMPUTERNAME) { $ui.W.txtPcNameHint.Text = (T 'hoje: {0}') -f $env:COMPUTERNAME; $ui.W.txtPcNameHint.Foreground = ConvertTo-FriasBrush '#5A5A5A' }
            elseif (Test-FriasPcName $s) { $ui.W.txtPcNameHint.Text = T 'ok, troca depois de reiniciar'; $ui.W.txtPcNameHint.Foreground = ConvertTo-FriasBrush '#21A121' }
            else { $ui.W.txtPcNameHint.Text = T 'até 15 letras, números ou hífen'; $ui.W.txtPcNameHint.Foreground = ConvertTo-FriasBrush '#D22F1E' }
        })
    $W.btnRunRestart.Add_Click({
            Show-FriasDialog 'Reiniciar agora?' 'Salve o que estiver aberto. O PC reinicia em 15 segundos.' -OkText 'Reiniciar' -OnOk {
                Start-Process shutdown.exe -ArgumentList '/r /t 15 /c "Frias.dev PC Setup: reiniciando para terminar o setup."'
                $global:FriasUi.W.txtStatus.Text = T 'Reiniciando em 15 segundos (para cancelar: shutdown /a).'
            }
        })
    $W.btnRunRetry.Add_Click({
            $ui = $global:FriasUi; $ids = @($ui.RunFails)
            if (-not $ids) { return }
            Start-FriasRunView -AppIds $ids -AppsOnly -Title (T 'Tentando de novo...')
            New-FriasWorker -Job 'install' -Arg @{ Ids = $ids; Manager = (& $global:FriasGetMgr) } -OnDone { Show-FriasRunDone $global:FriasRunDry; & $global:FriasDoScan }
        })
    $W.btnRunDefaults.Add_Click({ try { Start-Process 'ms-settings:defaultapps' } catch { } })
    $W.btnRunReport.Add_Click({ & $global:FriasGoTo 'navReport' })
    $W.btnRunLog.Add_Click({ & $global:FriasGoTo 'navLog' })
    $W.txtNeverRemove.Text = (Get-FriasNeverRemoveDefault) -join "`r`n"

    Build-FriasPresets
    Build-FriasAppsTab
    Build-FriasTweaksTab @{}
    Build-FriasCleanupTab
    Build-FriasDevStacks
    Build-FriasFocusOpts
    Build-FriasSystemPage
    # ícones: barra de ferramentas, títulos e banner da placa de vídeo
    $W.navMaint.Tag = Get-FriasIcon 'utilities-system-monitor' 16
    $navIcons = @{ navHome = 'go-home'; navApps = 'package-x-generic'; navTweaks = 'preferences-system'; navBloat = 'user-trash-full'
        navStartup = 'preferences-system-session'; navSystem = 'computer'; navDev = 'utilities-terminal'; navDiag = 'utilities-system-monitor'; navReport = 'x-office-presentation' }
    foreach ($k in $navIcons.Keys) { $W[$k].Tag = Get-FriasIcon $navIcons[$k] 16 }
    foreach ($p in @(@('navUndo', 'edit-undo'), @('navLog', 'text-x-generic'), @('navSettings', 'preferences-desktop'))) { $W[$p[0]].Content = New-FriasIconImage $p[1] 22 }
    $W.imgGpu.Source = Get-FriasIcon 'video-display' 32
    Add-FriasHeadingIcons $win
    Start-FriasIconLoader

    # --- idioma: troca reabre a janela no outro idioma, mantendo as escolhas
    $ui.Loading = $true
    if ($global:FriasCtx.Lang -eq 'en') { $W.rbLangEn.IsChecked = $true } else { $W.rbLangPt.IsChecked = $true }
    $ui.Loading = $false
    foreach ($rb in 'rbLangPt', 'rbLangEn') {
        $W[$rb].Add_Checked({
                param($s)
                $ui = $global:FriasUi
                if ($ui.Loading) { return }
                $lang = if ($s.Name -eq 'rbLangEn') { 'en' } else { 'pt' }
                if ($lang -eq $global:FriasCtx.Lang) { return }
                if ($ui.Busy) {
                    $ui.Loading = $true; $(if ($lang -eq 'en') { $ui.W.rbLangPt } else { $ui.W.rbLangEn }).IsChecked = $true; $ui.Loading = $false
                    Show-FriasDialog 'Só um instante' 'Ainda tem uma tarefa rodando. Assim que ela acabar, dá para trocar o idioma.' -InfoOnly
                    return
                }
                try { Set-FriasSetting 'lang' $lang } catch { }
                $ui.Relaunch = @{ Lang = $lang; Profile = $(if ($ui.Scan) { Get-FriasUiProfile } else { $ui.InitialProfile }) }
                $ui.ForceClose = $true
                $ui.Win.Close()
            })
    }

    # --- navegação
    $pages = [ordered]@{ navHome = 'pageHome'; navDiag = 'pageDiag'; navApps = 'pageApps'; navTweaks = 'pageTweaks'; navBloat = 'pageBloat'; navStartup = 'pageStartup'; navDev = 'pageDev'; navSystem = 'pageSystem'; navReport = 'pageReport'; navUndo = 'pageUndo'; navLog = 'pageLog'; navSettings = 'pageSettings' }
    $ui.Pages = $pages
    foreach ($nav in $pages.Keys) {
        $W[$nav].Add_Checked({
                param($s)
                $ui = $global:FriasUi
                foreach ($k in $ui.Pages.Keys) { $ui.W[$ui.Pages[$k]].Visibility = $(if ($k -eq $s.Name) { 'Visible' } else { 'Collapsed' }) }
                $ui.W.pageRun.Visibility = 'Collapsed'
                $ui.W.navMaint.IsChecked = ($s.Name -in 'navStartup', 'navDiag', 'navReport')
                $ui.W.txtCrumb.Text = "Frias.dev PC Setup  /  $($s.Content)"
            })
    }
    $W.txtCrumb.Text = "Frias.dev PC Setup  /  $($W.navHome.Content)"
    $global:FriasGoTo = { param($nav) $global:FriasUi.W[$nav].IsChecked = $true }

    $W.navMaint.Add_Click({
            $ui = $global:FriasUi
            if (-not $ui.MaintMenu) {
                $m = New-Object System.Windows.Controls.ContextMenu
                foreach ($it in @(@('navStartup', 'Inicialização', 'preferences-system-session', 'O que abre junto com o Windows'), @('navDiag', 'Diagnóstico', 'utilities-system-monitor', 'O que está pesando no PC agora'), @('navReport', 'Antes e depois', 'x-office-presentation', 'Compara o PC antes e depois de aplicar'))) {
                    $mi = New-Object System.Windows.Controls.MenuItem
                    $mi.Header = T $it[1]; $mi.Tag = $it[0]; $mi.ToolTip = T $it[3]
                    $mi.Icon = New-FriasIconImage $it[2] 16
                    $mi.Add_Click({ param($s) $global:FriasUi.W["$($s.Tag)"].IsChecked = $true })
                    [void]$m.Items.Add($mi)
                }
                $m.PlacementTarget = $ui.W.navMaint; $m.Placement = 'Bottom'
                $ui.MaintMenu = $m
            }
            $ui.MaintMenu.IsOpen = $true
            $cur = @('navStartup', 'navDiag', 'navReport' | Where-Object { $ui.W[$_].IsChecked })
            $ui.W.navMaint.IsChecked = [bool]$cur
        })

    # --- janela sem moldura
    $W.btnMin.Add_Click({ $global:FriasUi.Win.WindowState = 'Minimized' })
    $W.btnMax.Add_Click({ $w = $global:FriasUi.Win; $w.WindowState = $(if ($w.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' }) })
    $W.btnClose.Add_Click({ $global:FriasUi.Win.Close() })
    $win.Add_StateChanged({
            $ui = $global:FriasUi
            $max = $ui.Win.WindowState -eq 'Maximized'
            # maximizada sem moldura passa um pouco da tela: compensa com margem
            $ui.W.root.Margin = $(if ($max) { '7' } else { '0' })
            $ui.W.btnMax.Content = $(if ($max) { [string][char]0xE923 } else { [string][char]0xE922 })
        })

    # --- diálogo
    $W.ovlCancel.Add_Click({ $global:FriasUi.W.ovl.Visibility = 'Collapsed'; $global:FriasUi.DialogOk = $null })
    $W.ovlOk.Add_Click({
            $ui = $global:FriasUi
            $ui.W.ovl.Visibility = 'Collapsed'
            $cb = $ui.DialogOk; $ui.DialogOk = $null
            if ($cb) { & $cb }
        })

    # --- timer: log, progresso, resumo e ícones
    $timer = New-Object System.Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $ui.Tick = 0
    $timer.Add_Tick({
            $ui = $global:FriasUi
            $ui.Tick++
            $line = $null; $sb = New-Object Text.StringBuilder
            while ($ui.Sync.Log.TryDequeue([ref]$line)) { [void]$sb.AppendLine($line) }
            if ($sb.Length) { $ui.W.txtLog.AppendText($sb.ToString()); $ui.W.txtLog.ScrollToEnd() }
            if ($ui.Busy) {
                if ($ui.Sync.ProgressTotal -gt 0) { $ui.W.pb.Value = [math]::Min(100, 100 * $ui.Sync.ProgressDone / $ui.Sync.ProgressTotal) }
                else { $ui.W.pb.Value = ($ui.W.pb.Value + 2) % 100 }
                if ($ui.Sync.ProgressText) { $ui.W.txtStatus.Text = $ui.Sync.ProgressText }
                if ($ui.Sync.Done) { Complete-FriasWorker }
            }
            foreach ($id in @($ui.IconDone.Keys)) {
                if (-not $ui.IconApplied.ContainsKey($id)) { $ui.IconApplied[$id] = $true; Set-FriasTileIcon $id $ui.IconDone[$id] }
            }
            if ($ui.RunActive) { Update-FriasRunView }
            if ($ui.Tick % 4 -eq 0) { Update-FriasSummary; Receive-FriasSideJobs; Update-FriasDiskBar; Update-FriasKitStates }
            if ($global:FriasCtx.Lang -eq 'en' -and $ui.W.txtStatus.Text -ne $ui.LastStatus) {
                $ui.LastStatus = Convert-FriasText $ui.W.txtStatus.Text; $ui.W.txtStatus.Text = $ui.LastStatus
            }
        })
    $timer.Start()

    # --- scan
    $global:FriasDoScan = {
        $global:FriasUi.W.txtStatus.Text = T 'Vendo o que tem nesse PC...'
        New-FriasWorker -Job 'scan' -OnDone {
            param($r)
            $ui = $global:FriasUi
            if (-not $r) { return }
            $first = -not $ui.Scan
            $ui.Scan = $r
            $ui.WslDefault = $r.WslDefault
            Update-FriasAppsInstalled $r
            Build-FriasTweaksTab $r.Tweaks
            Build-FriasBloatTab $r.Appx
            Build-FriasStartupTab $r.Startup
            Build-FriasStartupChart $r.Startup $r.StartupRam
            Update-FriasStacksFound $r.DevDetected
            Update-FriasGpuBanner $r.Gpu
            Update-FriasReportChart $r.LastCompare
            $ui.DiskSig = $null
            Build-FriasUndoTab $r.Journals
            Build-FriasStats $r.Snapshot
            Update-FriasFocusUi $r.Focus
            $ui.W.btnShowPost.Visibility = $(if ($r.PostReport) { 'Visible' } else { 'Collapsed' })
            $ui.W.btnPostReboot.Content = $(if ($r.PostPending) { T 'Medição agendada ✓' } else { T 'Medir depois de reiniciar' })
            if ($r.PostReport -and $first) { $ui.W.txtReport.Text = $r.PostReport }
            $ui.W.txtWslCurrent.Text = $r.WslCurrent
            $ui.W.txtDockerDisks.Text = $(if ($r.Docker) { ($r.Docker | ForEach-Object { '{0,6:N1} GB  {1}' -f $_.SizeGB, $_.Path }) -join "`n" } else { T 'Nenhum disco do Docker/WSL encontrado.' })
            if ($first) {
                if ($ui.InitialProfile) { Set-FriasUiProfile $ui.InitialProfile; $ui.ProfileName = $ui.InitialProfile.name }
                else {
                    $p = New-FriasEmptyProfile; $p.dev.wslconfig = $r.WslDefault; $p.dev.wslconfig.enabled = $false
                    $p.dev.defenderExclusions = $r.DefSuggest
                    Set-FriasUiProfile $p
                }
            }
            $ui.W.txtStatus.Text = T 'Pronto. Escolha um ponto de partida ou marque o que quiser.'
            if ($first) { Start-FriasUpgradeCheck; Start-FriasSystemScan }
            if (-not $ui.Diag) { & $global:FriasDoDiag }
        }
    }
    $global:FriasDoDiag = {
        $global:FriasUi.W.txtStatus.Text = T 'Medindo o PC...'
        New-FriasWorker -Job 'diag' -OnDone {
            param($r)
            $global:FriasUi.Diag = @($r)
            Build-FriasDiag @($r)
            $global:FriasUi.W.txtStatus.Text = T 'Pronto.'
        }
    }

    # --- eventos
    $W.btnImport.Add_Click({
            $dlg = New-Object Microsoft.Win32.OpenFileDialog
            $dlg.Filter = 'Perfil JSON (*.json)|*.json'
            if ($dlg.ShowDialog()) {
                try {
                    $p = Import-FriasProfile $dlg.FileName
                    Set-FriasUiProfile $p; $global:FriasUi.ProfileName = $p.name
                    foreach ($rb in $global:FriasUi.PresetButtons.Values) { $global:FriasUi.Loading = $true; $rb.IsChecked = $false; $global:FriasUi.Loading = $false }
                    $global:FriasUi.W.txtStatus.Text = "Perfil importado: $($p.name)"
                } catch { Show-FriasDialog 'Não deu para importar' "O arquivo não parece um perfil válido.`n`n$($_.Exception.Message)" -InfoOnly }
            }
        })
    $W.btnExport.Add_Click({
            $dlg = New-Object Microsoft.Win32.SaveFileDialog
            $dlg.Filter = 'Perfil JSON (*.json)|*.json'; $dlg.FileName = 'frias-perfil.json'
            if ($dlg.ShowDialog()) { Export-FriasProfile (Get-FriasUiProfile) $dlg.FileName; $global:FriasUi.W.txtStatus.Text = "Exportado: $($dlg.FileName)" }
        })

    $W.btnApply.Add_Click({
            $ui = $global:FriasUi
            $p = Get-FriasUiProfile
            $run = {
                $ui = $global:FriasUi
                $pl = Get-FriasUiProfile
                $global:FriasRunDry = [bool]$ui.W.chkDryRun.IsChecked
                Start-FriasRunView -AppIds @($pl.apps) -Title $(if ($global:FriasRunDry) { T 'Testando...' } else { T 'Aplicando...' })
                New-FriasWorker -Job 'plan' -Arg @{ Plan = $pl; NoRestore = [bool]$ui.W.chkNoRestore.IsChecked } -OnDone {
                    param($r)
                    if ($r) { $global:FriasUi.W.txtReport.Text = $r }
                    Show-FriasRunDone $global:FriasRunDry
                    & $global:FriasDoScan
                }
            }
            if ($ui.W.chkDryRun.IsChecked) { & $run; return }
            Show-FriasDialog 'Aplicar de verdade?' ("$(Get-FriasPlanSummary $p)`n`n" + (T 'Antes de mexer em qualquer coisa, a ferramenta cria um ponto de restauração e guarda uma cópia do registro.')) -OkText 'Aplicar' -OnOk $run
        })
    $W.btnCancel.Add_Click({ $global:FriasUi.Sync.Cancel = $true; $global:FriasUi.W.txtStatus.Text = T 'Parando assim que o passo atual terminar...' })

    $W.chkFossOnly.Add_Click({ Update-FriasAppFilter })
    $W.chkInstalledOnly.Add_Click({ Update-FriasAppFilter })
    $global:FriasSelApps = { @($global:FriasUi.AppChecks.Keys | Where-Object { $global:FriasUi.AppChecks[$_].IsChecked }) }
    $W.btnAppsSelectUpdates.Add_Click({ foreach ($id in $global:FriasUi.AppTiles.Keys) { if ($global:FriasUi.AppTiles[$id].Update) { $global:FriasUi.AppChecks[$id].IsChecked = $true } } })
    $W.btnAppsUpdate.Add_Click({
            $ids = & $global:FriasSelApps
            if (-not $ids) { Show-FriasDialog 'Nenhum app marcado' 'Marque os apps que quer atualizar.' -InfoOnly; return }
            & $global:FriasGoTo 'navLog'
            New-FriasWorker -Job 'update-apps' -Arg $ids -OnDone { & $global:FriasDoScan; Start-FriasUpgradeCheck }
        })
    $W.btnAppsUninstall.Add_Click({
            $ids = & $global:FriasSelApps
            if (-not $ids) { Show-FriasDialog 'Nenhum app marcado' 'Marque os apps que quer desinstalar.' -InfoOnly; return }
            $global:FriasTmpIds = $ids
            $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'uninstall-apps' -Arg $global:FriasTmpIds -OnDone { & $global:FriasDoScan } }
            if ($global:FriasUi.W.chkDryRun.IsChecked) { & $go; return }
            $names = ($ids | ForEach-Object { $global:FriasUi.AppTiles[$_].Name }) -join ', '
            Show-FriasDialog 'Desinstalar?' ((T 'Vai desinstalar {0}. Não tem como desfazer.') -f $names) -OkText 'Desinstalar' -OnOk $go
        })
    $W.rbUpdDefault.Add_Checked({ Update-FriasUpdateDesc })
    $W.rbUpdSecurity.Add_Checked({ Update-FriasUpdateDesc })
    $W.rbUpdPause.Add_Checked({ Update-FriasUpdateDesc })
    $W.btnUpdApply.Add_Click({
            $ui = $global:FriasUi
            $global:FriasTmpMode = if ($ui.W.rbUpdSecurity.IsChecked) { 'security' } elseif ($ui.W.rbUpdPause.IsChecked) { 'pause' } else { 'default' }
            $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'updates' -Arg $global:FriasTmpMode -OnDone { Start-FriasSystemScan } }
            if ($ui.W.chkDryRun.IsChecked) { & $go; return }
            Show-FriasDialog 'Mudar o Windows Update?' $ui.W.txtUpdDesc.Text -OkText 'Aplicar' -OnOk $go
        })
    $W.btnDnsApply.Add_Click({
            $ui = $global:FriasUi
            $global:FriasTmpDnsSel = @($ui.DnsButtons.Keys | Where-Object { $ui.DnsButtons[$_].IsChecked })[0]
            $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'dns' -Arg $global:FriasTmpDnsSel -OnDone { Start-FriasSystemScan } }
            if ($ui.W.chkDryRun.IsChecked) { & $go; return }
            Show-FriasDialog 'Trocar o DNS?' ((T 'As conexões ativas vão passar a usar {0}. Dá para voltar em Desfazer.') -f $ui.DnsButtons[$global:FriasTmpDnsSel].Content) -OkText 'Trocar' -OnOk $go
        })
    $W.spApps.Add_SizeChanged({ Update-FriasTileWidths })
    $W.txtAppSearch.Add_TextChanged({ $global:FriasUi.W.txtSearchHint.Visibility = $(if ($global:FriasUi.W.txtAppSearch.Text) { 'Collapsed' } else { 'Visible' }); Update-FriasAppFilter })
    $mgr = { $ui = $global:FriasUi; if ($ui.W.rbMgrWinget.IsChecked) { 'winget' } elseif ($ui.W.rbMgrChoco.IsChecked) { 'choco' } else { 'auto' } }
    $global:FriasGetMgr = $mgr
    $W.btnAppsNone.Add_Click({ foreach ($cb in $global:FriasUi.AppChecks.Values) { $cb.IsChecked = $false } })
    $W.btnAppsInstall.Add_Click({
            $ids = @($global:FriasUi.AppChecks.Keys | Where-Object { $global:FriasUi.AppChecks[$_].IsChecked })
            if (-not $ids) { Show-FriasDialog 'Nenhum app marcado' 'Marque os apps que quer instalar.' -InfoOnly; return }
            $global:FriasRunDry = [bool]$global:FriasUi.W.chkDryRun.IsChecked
            Start-FriasRunView -AppIds $ids -AppsOnly -Title (T 'Instalando apps...')
            New-FriasWorker -Job 'install' -Arg @{ Ids = $ids; Manager = (& $global:FriasGetMgr) } -OnDone { Show-FriasRunDone $global:FriasRunDry; & $global:FriasDoScan }
        })
    $W.btnAppsUpgrade.Add_Click({ & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'upgrade' -Arg (& $global:FriasGetMgr) -OnDone { } })

    foreach ($rb in 'rbLvAll', 'rbLvSafe', 'rbLvAdv', 'rbLvAgg') { $W[$rb].Add_Checked({ Update-FriasTweakFilter }) }
    $W.btnTweakSafe.Add_Click({ foreach ($t in Get-FriasTweaks) { if ($t.Level -eq 'Seguro') { $global:FriasUi.TweakChecks[$t.Id].IsChecked = $true } } })
    $W.btnTweakNone.Add_Click({ foreach ($cb in $global:FriasUi.TweakChecks.Values) { $cb.IsChecked = $false } })

    $W.btnExclAdd.Add_Click({
            $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
            $dlg.Description = 'Pasta de código ou cache para o Defender ignorar'
            if ($dlg.ShowDialog() -eq 'OK') {
                $p = $dlg.SelectedPath
                $bad = @($env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:USERPROFILE, [Environment]::GetFolderPath('MyDocuments'), (Join-Path $env:USERPROFILE 'Downloads'), $env:TEMP)
                if ($bad -contains $p.TrimEnd('\')) { Show-FriasDialog 'Pasta ampla demais' "Excluir '$p' do antivírus deixaria muita coisa sem proteção. Escolha uma pasta de projeto ou de cache." -InfoOnly; return }
                if (-not ($global:FriasUi.W.lbExcl.Items -contains $p)) { [void]$global:FriasUi.W.lbExcl.Items.Add($p) }
            }
        })
    $W.btnExclRemove.Add_Click({ $s = $global:FriasUi.W.lbExcl.SelectedItem; if ($s) { $global:FriasUi.W.lbExcl.Items.Remove($s) } })

    $W.btnMeasure.Add_Click({
            New-FriasWorker -Job 'measure' -Arg @($global:FriasUi.CleanupChecks.Keys) -OnDone {
                param($r)
                foreach ($m in @($r)) {
                    $t = $global:FriasUi.CleanupSizes[$m.Id]
                    if ($t) { $t.Text = $(if ($m.SizeGB -ge 0.01) { '~{0:N2} GB' -f $m.SizeGB } else { T 'só dá para medir na hora' }) }; $global:FriasUi.CleanupGB[$m.Id] = [double]$m.SizeGB
                }
            }
        })
    $W.btnDockerSettings.Add_Click({
            $exe = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
            if (Test-Path $exe) { Start-Process $exe } else { Show-FriasDialog 'Docker Desktop não encontrado' 'Instale pelo catálogo de apps (Docker Desktop).' -InfoOnly }
        })

    $W.btnGpu.Add_Click({
            $ui = $global:FriasUi; $tgt = $ui.GpuTarget
            if (-not $tgt) { return }
            if ($tgt.AppId -and $ui.AppChecks[$tgt.AppId]) {
                $ui.AppChecks[$tgt.AppId].IsChecked = $true; $ui.W.btnGpu.Content = T 'Marcado ✓'; $ui.W.btnGpu.IsEnabled = $false
            } else { try { Start-Process $tgt.Url } catch { } }
        })
    $W.btnShareCopy.Add_Click({
            $ui = $global:FriasUi
            $code = ConvertTo-FriasShareCode (Get-FriasUiProfile)
            [System.Windows.Clipboard]::SetText((Get-FriasShareCommand $code))
            $ui.W.txtStatus.Text = (T 'Comando copiado ({0} caracteres). É só mandar: quem colar no PowerShell abre com o seu setup marcado.') -f (Get-FriasShareCommand $code).Length
        })
    $W.btnSharePaste.Add_Click({
            Show-FriasDialog 'Abrir um setup compartilhado' 'Cole o comando, o código (fs1.…) ou o link que te mandaram. Ele só marca as opções: você revisa tudo antes de aplicar.' -OkText 'Abrir' -WithInput -OnOk {
                $ui = $global:FriasUi
                $s = "$($ui.W.ovlInput.Text)".Trim()
                if ($s -match '-Config\s+"?([^"\s]+)') { $s = $Matches[1] }   # colaram o comando inteiro
                if (-not $s) { return }
                try {
                    $p = Import-FriasProfileSource $s
                    Set-FriasUiProfile $p; $ui.ProfileName = $p.name
                    foreach ($rb in $ui.PresetButtons.Values) { $ui.Loading = $true; $rb.IsChecked = $false; $ui.Loading = $false }
                    $ui.W.txtStatus.Text = (T 'Setup aberto: {0} apps, {1} ajustes. Revise as telas e clique em {2}.') -f @($p.apps).Count, @($p.tweaks).Count, $ui.W.txtApply.Text
                } catch { Show-FriasDialog 'Não deu para abrir' ((T 'Esse código ou link não funcionou.') + "`n`n$($_.Exception.Message)") -InfoOnly }
            }
        })
    $W.btnStacksFound.Add_Click({
            $ui = $global:FriasUi
            foreach ($id in @($ui.StacksFound)) { $ui.StackChecks[$id].IsChecked = $true; Set-FriasStackSelection $id $true }
            $ui.W.spStacksFound.Visibility = 'Collapsed'
        })
    $W.btnDiagRun.Add_Click({ & $global:FriasDoDiag })
    $W.btnHomeDiag.Add_Click({ & $global:FriasGoTo 'navDiag' })
    $W.btnPostReboot.Add_Click({
            New-FriasWorker -Job 'postreboot' -OnDone {
                param($r)
                $ui = $global:FriasUi
                if ($r) { $ui.W.btnPostReboot.Content = 'Medição agendada ✓'; $ui.W.txtStatus.Text = 'Agendado: 3 minutos depois do próximo login a ferramenta mede o PC sozinha.' }
                else { $ui.W.txtStatus.Text = $(if ($ui.W.chkDryRun.IsChecked) { T 'Modo teste: nada foi agendado. Desligue o modo teste para agendar.' } else { 'Não deu para agendar: veja o Log.' }) }
            }
        })
    $W.btnShowPost.Add_Click({ if ($global:FriasUi.Scan.PostReport) { $global:FriasUi.W.txtReport.Text = $global:FriasUi.Scan.PostReport } })
    $W.chkFocus.Add_Click({
            $ui = $global:FriasUi
            $on = [bool]$ui.W.chkFocus.IsChecked
            $opts = @($ui.FocusChecks.Values | Where-Object IsChecked | ForEach-Object { "$($_.Tag)" })
            if ($on -and -not $opts) { $ui.W.chkFocus.IsChecked = $false; Show-FriasDialog 'Nada marcado' 'Marque pelo menos uma opção do Modo Foco.' -InfoOnly; return }
            $job = if ($on) { 'focus-on' } else { 'focus-off' }
            New-FriasWorker -Job $job -Arg $opts -OnDone {
                param($state)
                Update-FriasFocusUi $state
                $ui = $global:FriasUi
                if ($ui.W.chkDryRun.IsChecked) { $ui.W.txtStatus.Text = T 'Modo teste: o Log mostra o que seria fechado. Desligue o modo teste para valer.' }
            }
        })
    $W.btnCompare.Add_Click({ New-FriasWorker -Job 'compare' -OnDone { param($r) if ($r) { $global:FriasUi.W.txtReport.Text = "$($r.Text)"; Update-FriasReportChart $r.Data } } })
    $W.btnBaseline.Add_Click({ New-FriasWorker -Job 'baseline' -OnDone { param($r) $global:FriasUi.W.txtReport.Text = "$r" } })
    $W.btnOpenReports.Add_Click({ Initialize-FriasState; Start-Process explorer.exe (Join-Path $global:FriasCtx.StateDir 'reports') })
    $W.btnOpenState.Add_Click({ Initialize-FriasState; Start-Process explorer.exe $global:FriasCtx.StateDir })
    $W.btnRestoreUi.Add_Click({ Start-Process rstrui.exe })
    $W.btnClearIcons.Add_Click({
            $ui = $global:FriasUi
            Get-ChildItem (Join-Path $global:FriasCtx.StateDir 'icons') -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
            $ui.IconDone.Clear(); $ui.IconApplied = @{}
            Build-FriasAppsTab
            if ($ui.Scan) { Update-FriasAppsInstalled $ui.Scan }
            Start-FriasIconLoader
            $ui.W.txtStatus.Text = 'Baixando os ícones de novo...'
        })

    $global:FriasUndo = {
        param([string[]]$ids)
        if (-not $ids) { Show-FriasDialog 'Nada marcado' 'Marque o que quer desfazer.' -InfoOnly; return }
        $global:FriasUndoIds = $ids
        $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'undo' -Arg $global:FriasUndoIds -OnDone { & $global:FriasDoScan } }
        if ($global:FriasUi.W.chkDryRun.IsChecked) { & $go; return }
        Show-FriasDialog 'Desfazer?' ((T 'Volta {0} item(s) para como estava antes.') -f $ids.Count) -OkText 'Desfazer' -OnOk $go
    }
    $W.btnUndoSel.Add_Click({ & $global:FriasUndo @($global:FriasUi.UndoChecks.Keys | Where-Object { $global:FriasUi.UndoChecks[$_].IsChecked }) })
    $W.btnUndoAll.Add_Click({ & $global:FriasUndo @($global:FriasUi.UndoChecks.Keys) })

    $win.Add_Closing({
            param($s, $e)
            $ui = $global:FriasUi
            if ($ui.Busy -and -not $ui.ForceClose) {
                $e.Cancel = $true
                Show-FriasDialog 'Tem uma tarefa rodando' 'Se fechar agora, ela para depois do passo atual. Fechar mesmo assim?' -OkText 'Fechar' -OnOk {
                    $global:FriasUi.Sync.Cancel = $true; $global:FriasUi.ForceClose = $true; $global:FriasUi.Win.Close()
                }
            }
        })
    $win.Add_ContentRendered({ Update-FriasSummary; & $global:FriasDoScan })

    Write-FriasLog "Frias.dev PC Setup $($global:FriasCtx.Version) iniciado ($(if ($global:FriasCtx.IsAdmin) { 'admin' } else { 'sem admin' }))." info
    [void]$win.ShowDialog()
    foreach ($j in @($ui.SideJobs.Values)) { try { $j.PS.Stop(); $j.PS.Dispose() } catch { } }
    $timer.Stop()
    try { $ui.IconPS.Stop(); $ui.IconPS.Dispose() } catch { }
    $global:FriasCtx.Sync = $null
    return $ui.Relaunch
}
