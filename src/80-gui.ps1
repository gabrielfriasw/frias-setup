# ---------------------------------------------------------------------------
# GUI WPF: janela sem moldura (WindowChrome), sidebar, páginas e diálogo
# próprio. O trabalho pesado roda num runspace separado; log e progresso
# voltam por uma hashtable sincronizada. Os ícones dos apps baixam num
# segundo runspace e ficam em cache em StateDir\icons.
# ---------------------------------------------------------------------------

$global:FriasXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Frias.dev PC Setup" Width="1320" Height="840" MinWidth="1120" MinHeight="680"
        WindowStartupLocation="CenterScreen" WindowStyle="None" ResizeMode="CanResize"
        Background="#09090B" Foreground="#F4F4F5" UseLayoutRounding="True" SnapsToDevicePixels="True"
        FontFamily="Segoe UI Variable Text, Segoe UI" FontSize="13">
  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="44" ResizeBorderThickness="6" GlassFrameThickness="0" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>

  <Window.Resources>
    <FontFamily x:Key="Icons">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>
    <FontFamily x:Key="Display">Segoe UI Variable Display, Segoe UI</FontFamily>
    <FontFamily x:Key="Mono">Cascadia Mono, Consolas</FontFamily>

    <!-- botões -->
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="#E4E4E7"/>
      <Setter Property="Background" Value="#16161A"/>
      <Setter Property="BorderBrush" Value="#26262D"/>
      <Setter Property="Padding" Value="14,8"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8"/>
              <Border x:Name="hv" Background="#12FFFFFF" CornerRadius="8" Visibility="Collapsed"/>
              <ContentPresenter Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="hv" Property="Visibility" Value="Visible"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#006DFD"/>
      <Setter Property="BorderBrush" Value="#1A7DFF"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Chrome" TargetType="Button">
      <Setter Property="Width" Value="46"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="Foreground" Value="#A1A1AA"/>
      <Setter Property="FontFamily" Value="{StaticResource Icons}"/>
      <Setter Property="FontSize" Value="10"/>
      <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="Transparent"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#1C1C22"/><Setter Property="Foreground" Value="White"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="ChromeClose" TargetType="Button" BasedOn="{StaticResource Chrome}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="Transparent"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#E81123"/><Setter Property="Foreground" Value="White"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- campos -->
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="#111114"/>
      <Setter Property="Foreground" Value="#F4F4F5"/>
      <Setter Property="BorderBrush" Value="#24242B"/>
      <Setter Property="CaretBrush" Value="#F4F4F5"/>
      <Setter Property="SelectionBrush" Value="#006DFD"/>
      <Setter Property="Padding" Value="10,7"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TextBox">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="8">
              <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#006DFD"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- switch (toggle) -->
    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#F4F4F5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <ContentPresenter VerticalAlignment="Center" Margin="0,0,18,0"/>
              <Border x:Name="track" Grid.Column="1" Width="38" Height="22" CornerRadius="11" Background="#27272F" VerticalAlignment="Center">
                <Ellipse x:Name="thumb" Width="16" Height="16" Fill="#8A8A96" HorizontalAlignment="Left" Margin="3,0"/>
              </Border>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="track" Property="Background" Value="#006DFD"/>
                <Setter TargetName="thumb" Property="Fill" Value="White"/>
                <Setter TargetName="thumb" Property="HorizontalAlignment" Value="Right"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- tile de app -->
    <Style x:Key="Tile" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#F4F4F5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Border x:Name="bd" Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="12" Padding="12,10">
              <Grid>
                <ContentPresenter VerticalAlignment="Center"/>
                <Border x:Name="dot" Width="18" Height="18" CornerRadius="9" Background="#006DFD" HorizontalAlignment="Right" VerticalAlignment="Center" Visibility="Collapsed">
                  <TextBlock Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="9" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                </Border>
              </Grid>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#141418"/><Setter TargetName="bd" Property="BorderBrush" Value="#2C2C35"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#0A1424"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="#006DFD"/>
                <Setter TargetName="dot" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- checkbox pequeno -->
    <Style x:Key="Check" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#E4E4E7"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <StackPanel Orientation="Horizontal" Background="Transparent">
              <Border x:Name="box" Width="16" Height="16" CornerRadius="4" BorderBrush="#3A3A44" BorderThickness="1.5" Background="Transparent" VerticalAlignment="Center">
                <TextBlock x:Name="mk" Text="&#xE73E;" FontFamily="{StaticResource Icons}" FontSize="9" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
              </Border>
              <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="box" Property="BorderBrush" Value="#5A5A66"/></Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="box" Property="Background" Value="#006DFD"/>
                <Setter TargetName="box" Property="BorderBrush" Value="#006DFD"/>
                <Setter TargetName="mk" Property="Visibility" Value="Visible"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- navegação -->
    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#9A9AA6"/>
      <Setter Property="GroupName" Value="nav"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="Transparent" CornerRadius="8" Padding="12,9" Margin="0,1">
              <StackPanel Orientation="Horizontal">
                <TextBlock Text="{TemplateBinding Tag}" FontFamily="{StaticResource Icons}" FontSize="15" Width="22" VerticalAlignment="Center"/>
                <ContentPresenter Margin="8,0,0,0" VerticalAlignment="Center"/>
              </StackPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#131317"/><Setter Property="Foreground" Value="#E4E4E7"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="Background" Value="#18181D"/><Setter Property="Foreground" Value="White"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- controle segmentado -->
    <Style x:Key="Seg" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#9A9AA6"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="Transparent" CornerRadius="6" Padding="12,5">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#E4E4E7"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="Background" Value="#232329"/><Setter Property="Foreground" Value="White"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- chip (filtros) -->
    <Style x:Key="Chip" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#A1A1AA"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Margin" Value="0,0,8,8"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="#111114" BorderBrush="#1F1F26" BorderThickness="1" CornerRadius="14" Padding="12,5">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#2E2E38"/><Setter Property="Foreground" Value="#E4E4E7"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="Background" Value="#F4F4F5"/><Setter TargetName="bd" Property="BorderBrush" Value="#F4F4F5"/><Setter Property="Foreground" Value="#09090B"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- card de perfil -->
    <Style x:Key="PresetCard" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#F4F4F5"/>
      <Setter Property="GroupName" Value="preset"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="bd" Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="14" Padding="18" Width="184" Height="176" Margin="0,0,12,12">
              <ContentPresenter/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#2C2C35"/><Setter TargetName="bd" Property="Background" Value="#141418"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="bd" Property="BorderBrush" Value="#006DFD"/><Setter TargetName="bd" Property="Background" Value="#0A1424"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- scrollbar fina -->
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="10"/>
      <Setter Property="MinWidth" Value="10"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb>
                <Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border CornerRadius="3" Background="#2A2A32" Margin="3,2"/></ControlTemplate></Thumb.Template></Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="MinWidth" Value="0"/>
          <Setter Property="Height" Value="10"/>
          <Setter Property="MinHeight" Value="10"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Track x:Name="PART_Track">
                  <Track.Thumb>
                    <Thumb><Thumb.Template><ControlTemplate TargetType="Thumb"><Border CornerRadius="3" Background="#2A2A32" Margin="2,3"/></ControlTemplate></Thumb.Template></Thumb>
                  </Track.Thumb>
                </Track>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>

    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="#1C1C22"/>
      <Setter Property="Foreground" Value="#E4E4E7"/>
      <Setter Property="BorderBrush" Value="#2C2C35"/>
      <Setter Property="Padding" Value="8,5"/>
    </Style>

    <Style TargetType="ListBox">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Foreground" Value="#E4E4E7"/>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Border x:Name="bd" CornerRadius="6" Padding="10,6" Background="Transparent"><ContentPresenter/></Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#16161A"/></Trigger>
              <Trigger Property="IsSelected" Value="True"><Setter TargetName="bd" Property="Background" Value="#0A1424"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ProgressBar">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ProgressBar">
            <Grid>
              <Border x:Name="PART_Track" Background="Transparent"/>
              <Border x:Name="PART_Indicator" Background="#006DFD" HorizontalAlignment="Left"/>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="#0F0F12"/>
      <Setter Property="BorderBrush" Value="#1C1C22"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="14"/>
      <Setter Property="Padding" Value="20"/>
      <Setter Property="Margin" Value="0,0,0,16"/>
    </Style>
    <Style x:Key="H1" TargetType="TextBlock">
      <Setter Property="FontFamily" Value="{StaticResource Display}"/>
      <Setter Property="FontSize" Value="26"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#FAFAFA"/>
    </Style>
    <Style x:Key="Sub" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13.5"/>
      <Setter Property="Foreground" Value="#8A8A96"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="Margin" Value="0,6,0,22"/>
    </Style>
    <Style x:Key="H2" TargetType="TextBlock">
      <Setter Property="FontSize" Value="14.5"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#F4F4F5"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="FontSize" Value="11"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="#5C5C68"/>
      <Setter Property="Margin" Value="12,16,0,6"/>
    </Style>
    <Style x:Key="Muted" TargetType="TextBlock">
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Foreground" Value="#8A8A96"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
    </Style>
  </Window.Resources>

  <Border x:Name="root" BorderBrush="#1C1C22" BorderThickness="1">
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="232"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

      <!-- ===================== SIDEBAR ===================== -->
      <Border Grid.Column="0" Background="#0B0B0E" BorderBrush="#17171C" BorderThickness="0,0,1,0">
        <DockPanel Margin="12,14,12,14">
          <StackPanel DockPanel.Dock="Top" Orientation="Horizontal" Margin="10,4,0,14">
            <Border Width="30" Height="30" CornerRadius="9" Background="#006DFD">
              <TextBlock Text="f" FontFamily="{StaticResource Display}" FontWeight="Bold" FontSize="17" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-3,0,0"/>
            </Border>
            <StackPanel Margin="10,0,0,0" VerticalAlignment="Center">
              <TextBlock Text="frias.dev" FontFamily="{StaticResource Display}" FontWeight="SemiBold" FontSize="14.5"/>
              <TextBlock Text="PC Setup" FontSize="11" Foreground="#6B6B76"/>
            </StackPanel>
          </StackPanel>

          <StackPanel DockPanel.Dock="Bottom">
            <Border Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="8" Padding="3" Margin="0,0,0,8">
              <UniformGrid Columns="2">
                <RadioButton x:Name="rbLangPt" Style="{StaticResource Seg}" GroupName="lang" Content="Português"/>
                <RadioButton x:Name="rbLangEn" Style="{StaticResource Seg}" GroupName="lang" Content="English"/>
              </UniformGrid>
            </Border>
            <Border Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="12" Padding="14,12">
              <CheckBox x:Name="chkDryRun" Style="{StaticResource Switch}" IsChecked="True">
                <StackPanel>
                  <TextBlock Text="Modo simulação" FontWeight="SemiBold" FontSize="12.5"/>
                  <TextBlock x:Name="txtDryHint" Text="nada é alterado" FontSize="11" Foreground="#6B6B76"/>
                </StackPanel>
              </CheckBox>
            </Border>
            <TextBlock x:Name="txtSub" FontSize="10.5" Foreground="#4A4A55" Margin="6,10,0,0" TextWrapping="Wrap"/>
          </StackPanel>

          <StackPanel>
            <TextBlock Text="CONFIGURAR" Style="{StaticResource Label}"/>
            <RadioButton x:Name="navHome"    Style="{StaticResource Nav}" Tag="&#xE80F;" Content="Início" IsChecked="True"/>
            <RadioButton x:Name="navDiag"    Style="{StaticResource Nav}" Tag="&#xE9D9;" Content="Diagnóstico"/>
            <RadioButton x:Name="navApps"    Style="{StaticResource Nav}" Tag="&#xE71D;" Content="Apps"/>
            <RadioButton x:Name="navTweaks"  Style="{StaticResource Nav}" Tag="&#xE9E9;" Content="Tweaks"/>
            <RadioButton x:Name="navBloat"   Style="{StaticResource Nav}" Tag="&#xE74D;" Content="Bloatware"/>
            <RadioButton x:Name="navStartup" Style="{StaticResource Nav}" Tag="&#xE7E8;" Content="Inicialização"/>
            <RadioButton x:Name="navDev"     Style="{StaticResource Nav}" Tag="&#xE943;" Content="Dev"/>
            <RadioButton x:Name="navSystem"  Style="{StaticResource Nav}" Tag="&#xE770;" Content="Sistema"/>
            <TextBlock Text="ACOMPANHAR" Style="{StaticResource Label}"/>
            <RadioButton x:Name="navReport"  Style="{StaticResource Nav}" Tag="&#xE9D2;" Content="Relatório"/>
            <RadioButton x:Name="navUndo"    Style="{StaticResource Nav}" Tag="&#xE7A7;" Content="Desfazer"/>
            <RadioButton x:Name="navLog"     Style="{StaticResource Nav}" Tag="&#xE81C;" Content="Log"/>
            <RadioButton x:Name="navSettings" Style="{StaticResource Nav}" Tag="&#xE713;" Content="Ajustes"/>
          </StackPanel>
        </DockPanel>
      </Border>

      <!-- ===================== CONTEÚDO ===================== -->
      <Grid Grid.Column="1">
        <Grid.RowDefinitions><RowDefinition Height="44"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

        <DockPanel Grid.Row="0">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
            <Button x:Name="btnMin" Style="{StaticResource Chrome}" Content="&#xE921;"/>
            <Button x:Name="btnMax" Style="{StaticResource Chrome}" Content="&#xE922;"/>
            <Button x:Name="btnClose" Style="{StaticResource ChromeClose}" Content="&#xE8BB;"/>
          </StackPanel>
          <TextBlock x:Name="txtCrumb" VerticalAlignment="Center" Margin="40,0,0,0" FontSize="12" Foreground="#5C5C68"/>
        </DockPanel>

        <Grid Grid.Row="1" Margin="40,4,28,0">
          <!-- INÍCIO -->
          <ScrollViewer x:Name="pageHome" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,12,24">
              <TextBlock Text="Seu Windows, do seu jeito." Style="{StaticResource H1}" FontSize="30"/>
              <TextBlock Style="{StaticResource Sub}" Text="Escolha um perfil para começar. Ele só marca as opções nas outras telas: você revisa tudo e nada muda até clicar em Aplicar."/>
              <WrapPanel x:Name="wpPresets"/>
              <DockPanel Width="980" HorizontalAlignment="Left" Margin="0,22,0,12">
                <Button x:Name="btnHomeDiag" DockPanel.Dock="Right" Content="Ver diagnóstico" Padding="12,5" Visibility="Collapsed"/>
                <TextBlock Text="Esta máquina agora" Style="{StaticResource H2}" VerticalAlignment="Center"/>
              </DockPanel>
              <UniformGrid x:Name="ugStats" Columns="4" HorizontalAlignment="Left" Width="980"/>
              <TextBlock Text="Modo Foco" Style="{StaticResource H2}" Margin="0,22,0,12"/>
              <Border Style="{StaticResource Card}" Width="968" HorizontalAlignment="Left">
                <StackPanel>
                  <CheckBox x:Name="chkFocus" Style="{StaticResource Switch}">
                    <StackPanel>
                      <TextBlock x:Name="txtFocusTitle" Text="Liberar o PC para jogar ou renderizar" Style="{StaticResource H2}" FontSize="13.5"/>
                      <TextBlock x:Name="txtFocusSub" Style="{StaticResource Muted}" Text="Temporário: ao desligar, tudo volta como estava. Não precisa reiniciar."/>
                    </StackPanel>
                  </CheckBox>
                  <WrapPanel x:Name="wpFocusOpts" Margin="0,14,0,0"/>
                </StackPanel>
              </Border>
              <TextBlock Text="Perfil em JSON" Style="{StaticResource H2}" Margin="0,22,0,6"/>
              <TextBlock Style="{StaticResource Muted}" Text="Salve suas escolhas para usar em outro PC, ou carregue um perfil exportado." Margin="0,0,0,12"/>
              <StackPanel Orientation="Horizontal">
                <Button x:Name="btnImport"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8E5;" FontFamily="{StaticResource Icons}" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Importar perfil"/></StackPanel></Button>
                <Button x:Name="btnExport" Margin="8,0,0,0"><StackPanel Orientation="Horizontal"><TextBlock Text="&#xE74E;" FontFamily="{StaticResource Icons}" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Exportar perfil"/></StackPanel></Button>
              </StackPanel>
            </StackPanel>
          </ScrollViewer>

          <!-- DIAGNÓSTICO -->
          <DockPanel x:Name="pageDiag" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Diagnóstico" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,6,0,16" Text="O que realmente pesa nesta máquina, medido agora. Só leitura: as correções marcam o tweak certo e passam pelo fluxo normal (simulação, confirmação e desfazer)."/>
              <DockPanel Margin="0,0,12,16">
                <Button x:Name="btnDiagRun" DockPanel.Dock="Right" Content="Rodar de novo"/>
                <WrapPanel x:Name="wpDiagSummary" VerticalAlignment="Center"/>
              </DockPanel>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="spDiag" Margin="0,0,12,24"/></ScrollViewer>
          </DockPanel>

          <!-- APPS -->
          <DockPanel x:Name="pageApps" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Apps" Style="{StaticResource H1}"/>
              <TextBlock x:Name="txtAppsSub" Style="{StaticResource Sub}" Margin="0,6,0,14" Text="Clique nos apps para marcar. Ponto verde: instalado. Ponto azul: tem atualização."/>
              <DockPanel Margin="0,0,12,12">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                  <Button x:Name="btnAppsUninstall" Content="Desinstalar"/>
                  <Button x:Name="btnAppsUpdate" Content="Atualizar" Margin="8,0,0,0"/>
                  <Button x:Name="btnAppsInstall" Style="{StaticResource Primary}" Content="Instalar" Margin="8,0,0,0"/>
                </StackPanel>
                <Grid Width="230" HorizontalAlignment="Left">
                  <TextBox x:Name="txtAppSearch" Padding="34,7,10,7"/>
                  <TextBlock Text="&#xE721;" FontFamily="{StaticResource Icons}" Foreground="#6B6B76" VerticalAlignment="Center" Margin="12,0,0,0" IsHitTestVisible="False"/>
                </Grid>
                <Border Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="8" Padding="3" Margin="12,0,0,0" HorizontalAlignment="Left">
                  <StackPanel Orientation="Horizontal">
                    <RadioButton x:Name="rbMgrAuto" Style="{StaticResource Seg}" GroupName="mgr" Content="Auto" IsChecked="True" ToolTip="winget primeiro; se falhar, Chocolatey"/>
                    <RadioButton x:Name="rbMgrWinget" Style="{StaticResource Seg}" GroupName="mgr" Content="winget"/>
                    <RadioButton x:Name="rbMgrChoco" Style="{StaticResource Seg}" GroupName="mgr" Content="Chocolatey"/>
                  </StackPanel>
                </Border>
                <CheckBox x:Name="chkFossOnly" Style="{StaticResource Check}" Margin="14,0,0,0" VerticalAlignment="Center"><TextBlock Text="Só código aberto" FontSize="12.5"/></CheckBox>
                <CheckBox x:Name="chkInstalledOnly" Style="{StaticResource Check}" Margin="14,0,0,0" VerticalAlignment="Center"><TextBlock Text="Só instalados" FontSize="12.5"/></CheckBox>
              </DockPanel>
              <WrapPanel x:Name="wpAppCats" Margin="0,0,12,4"/>
              <DockPanel Margin="0,0,12,10">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
                  <TextBlock x:Name="txtAppsUpdInfo" Foreground="#6B6B76" FontSize="12" VerticalAlignment="Center" Margin="0,0,10,8"/>
                  <Button x:Name="btnAppsSelectUpdates" Padding="12,4" Margin="0,0,8,8" Visibility="Collapsed"/>
                  <Button x:Name="btnAppsUpgrade" Content="Atualizar todos" Padding="12,4" Margin="0,0,8,8"/>
                  <Button x:Name="btnAppsNone" Content="Limpar seleção" Padding="12,4" Margin="0,0,0,8"/>
                </StackPanel>
                <TextBlock Text="Kits" Foreground="#6B6B76" FontSize="12" VerticalAlignment="Top" Margin="2,5,12,0"/>
                <WrapPanel x:Name="wpKits"/>
              </DockPanel>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="spApps" Margin="0,0,12,24"/></ScrollViewer>
          </DockPanel>

          <!-- TWEAKS -->
          <DockPanel x:Name="pageTweaks" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Tweaks" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,6,0,16" Text="Cada tweak guarda o valor original antes de mudar, então dá para desfazer um por um."/>
              <DockPanel Margin="0,0,12,16">
                <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
                  <Button x:Name="btnTweakNone" Content="Limpar seleção"/>
                  <Button x:Name="btnTweakSafe" Content="Marcar os seguros" Margin="8,0,0,0"/>
                </StackPanel>
                <Border Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="8" Padding="3" HorizontalAlignment="Left">
                  <StackPanel Orientation="Horizontal">
                    <RadioButton x:Name="rbLvAll" Style="{StaticResource Seg}" GroupName="lv" Content="Todos" IsChecked="True"/>
                    <RadioButton x:Name="rbLvSafe" Style="{StaticResource Seg}" GroupName="lv" Content="Seguro"/>
                    <RadioButton x:Name="rbLvAdv" Style="{StaticResource Seg}" GroupName="lv" Content="Avançado"/>
                    <RadioButton x:Name="rbLvAgg" Style="{StaticResource Seg}" GroupName="lv" Content="Agressivo"/>
                  </StackPanel>
                </Border>
              </DockPanel>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="spTweaks" Margin="0,0,12,24"/></ScrollViewer>
          </DockPanel>

          <!-- BLOATWARE -->
          <DockPanel x:Name="pageBloat" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Bloatware" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Apps da Store que vieram de fábrica. O que está em &quot;Nunca remover&quot; fica protegido, mesmo se você marcar."/>
            </StackPanel>
            <Grid>
              <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="300"/></Grid.ColumnDefinitions>
              <ScrollViewer Grid.Column="0" VerticalScrollBarVisibility="Auto">
                <StackPanel Margin="0,0,16,24">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Lista conhecida" Style="{StaticResource H2}" Margin="0,0,0,10"/>
                      <WrapPanel x:Name="wpBloat"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Outros apps instalados" Style="{StaticResource H2}"/>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,4,0,10" Text="Tudo que não está na lista acima nem em &quot;Nunca remover&quot;."/>
                      <WrapPanel x:Name="wpBloatOther"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
              </ScrollViewer>
              <Border Grid.Column="1" Style="{StaticResource Card}" VerticalAlignment="Top" Margin="0,0,12,0">
                <StackPanel>
                  <TextBlock Text="Nunca remover" Style="{StaticResource H2}"/>
                  <TextBlock Style="{StaticResource Muted}" Margin="0,4,0,10" Text="Um pacote por linha, aceita *. Vai junto no perfil."/>
                  <TextBox x:Name="txtNeverRemove" Height="300" AcceptsReturn="True" VerticalScrollBarVisibility="Auto" FontFamily="{StaticResource Mono}" FontSize="11.5"/>
                  <CheckBox x:Name="chkDeprovision" Style="{StaticResource Switch}" Margin="0,14,0,0">
                    <TextBlock Text="Remover também para novos usuários" TextWrapping="Wrap" FontSize="12.5"/>
                  </CheckBox>
                  <Border Background="#1A1405" BorderBrush="#3A2C08" BorderThickness="1" CornerRadius="8" Padding="10,8" Margin="0,14,0,0">
                    <TextBlock Foreground="#E8B64C" TextWrapping="Wrap" FontSize="12" Text="App removido não tem desfazer automático. Dá para reinstalar pela Microsoft Store."/>
                  </Border>
                </StackPanel>
              </Border>
            </Grid>
          </DockPanel>

          <!-- INICIALIZAÇÃO -->
          <DockPanel x:Name="pageStartup" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Inicialização" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Desligue o que não precisa abrir junto com o Windows. Funciona igual ao Gerenciador de Tarefas, então dá para religar a qualquer momento."/>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto">
              <Border Style="{StaticResource Card}" Padding="20,8" Margin="0,0,12,24" VerticalAlignment="Top"><StackPanel x:Name="spStartup"/></Border>
            </ScrollViewer>
          </DockPanel>

          <!-- DEV -->
          <DockPanel x:Name="pageDev" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Dev" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="WSL e Docker com teto de RAM, antivírus fora das pastas de código e limpeza de caches."/>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto">
              <Grid Margin="0,0,12,24">
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <CheckBox x:Name="chkWsl" Style="{StaticResource Switch}">
                        <StackPanel><TextBlock Text=".wslconfig" Style="{StaticResource H2}"/><TextBlock Style="{StaticResource Muted}" Text="Limita a RAM da VM do WSL/Docker (sem isso ela pega até 50% da memória)."/></StackPanel>
                      </CheckBox>
                      <Grid Margin="0,16,0,0">
                        <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/><ColumnDefinition Width="12"/><ColumnDefinition/></Grid.ColumnDefinitions>
                        <StackPanel Grid.Column="0"><TextBlock Style="{StaticResource Muted}" Text="RAM (GB)" Margin="0,0,0,6"/><TextBox x:Name="txtWslMem"/></StackPanel>
                        <StackPanel Grid.Column="2"><TextBlock Style="{StaticResource Muted}" Text="CPUs" Margin="0,0,0,6"/><TextBox x:Name="txtWslCpu"/></StackPanel>
                        <StackPanel Grid.Column="4"><TextBlock Style="{StaticResource Muted}" Text="Swap (GB)" Margin="0,0,0,6"/><TextBox x:Name="txtWslSwap"/></StackPanel>
                        <StackPanel Grid.Column="6"><TextBlock Style="{StaticResource Muted}" Text="Ociosa (s)" Margin="0,0,0,6"/><TextBox x:Name="txtWslIdle"/></StackPanel>
                      </Grid>
                      <TextBlock Style="{StaticResource Muted}" Text="Devolver RAM ao Windows" Margin="0,16,0,6"/>
                      <Border Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="8" Padding="3" HorizontalAlignment="Left">
                        <StackPanel Orientation="Horizontal">
                          <RadioButton x:Name="rbReclaimDrop" Style="{StaticResource Seg}" GroupName="reclaim" Content="dropCache" IsChecked="True"/>
                          <RadioButton x:Name="rbReclaimGradual" Style="{StaticResource Seg}" GroupName="reclaim" Content="gradual"/>
                          <RadioButton x:Name="rbReclaimOff" Style="{StaticResource Seg}" GroupName="reclaim" Content="desligado"/>
                        </StackPanel>
                      </Border>
                      <CheckBox x:Name="chkWslSparse" Style="{StaticResource Switch}" Margin="0,16,0,0"><TextBlock Text="Disco esparso: o .vhdx encolhe sozinho" FontSize="12.5"/></CheckBox>
                      <CheckBox x:Name="chkWslShutdown" Style="{StaticResource Switch}" Margin="0,10,0,0"><TextBlock Text="Reiniciar o WSL no fim (fecha Docker e distros)" FontSize="12.5"/></CheckBox>
                      <TextBlock Style="{StaticResource Muted}" Text="Arquivo atual" Margin="0,16,0,6"/>
                      <TextBox x:Name="txtWslCurrent" IsReadOnly="True" Height="130" FontFamily="{StaticResource Mono}" FontSize="11.5" VerticalScrollBarVisibility="Auto" Foreground="#A1A1AA"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Discos do Docker e WSL" Style="{StaticResource H2}"/>
                      <TextBlock x:Name="txtDockerDisks" FontFamily="{StaticResource Mono}" FontSize="11.5" Foreground="#A1A1AA" Margin="0,10,0,0" TextWrapping="Wrap" Text="..."/>
                      <CheckBox x:Name="chkCompact" Style="{StaticResource Switch}" Margin="0,14,0,0"><TextBlock Text="Compactar os .vhdx (fecha Docker e WSL)" FontSize="12.5"/></CheckBox>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,12,0,10" Text="Para mudar o disco de lugar, use Docker Desktop › Settings › Resources › Advanced › Disk image location. Ele move os dados sem perder as imagens."/>
                      <Button x:Name="btnDockerSettings" Content="Abrir o Docker Desktop" HorizontalAlignment="Left"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
                <StackPanel Grid.Column="2">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Exclusões do Defender" Style="{StaticResource H2}"/>
                      <TextBlock Style="{StaticResource Muted}" Margin="0,4,0,10" Text="Acelera npm install, go build e o Docker. Exclua só código e caches, nunca Downloads."/>
                      <Border Background="#0B0B0E" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="8" Padding="4">
                        <ListBox x:Name="lbExcl" Height="170" FontFamily="{StaticResource Mono}" FontSize="11.5"/>
                      </Border>
                      <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
                        <Button x:Name="btnExclAdd" Content="Adicionar pasta"/>
                        <Button x:Name="btnExclRemove" Content="Remover" Margin="8,0,0,0"/>
                      </StackPanel>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <DockPanel>
                        <Button x:Name="btnMeasure" DockPanel.Dock="Right" Content="Calcular tamanhos" Padding="10,5"/>
                        <StackPanel><TextBlock Text="Limpeza" Style="{StaticResource H2}"/><TextBlock Style="{StaticResource Muted}" Text="Cache e temporários. Não tem desfazer."/></StackPanel>
                      </DockPanel>
                      <StackPanel x:Name="spCleanup" Margin="0,8,0,0"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
              </Grid>
            </ScrollViewer>
          </DockPanel>

          <!-- SISTEMA -->
          <ScrollViewer x:Name="pageSystem" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,12,24">
              <TextBlock Text="Sistema" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Atualizações, DNS, recursos do Windows, reparos com um clique e atalhos para os painéis clássicos."/>
              <TextBlock x:Name="txtSysState" Foreground="#6B6B76" FontSize="12" Margin="0,-12,0,12"/>
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="Atualizações do Windows" Style="{StaticResource H2}"/>
                      <TextBlock x:Name="txtUpdState" Style="{StaticResource Muted}" Margin="0,4,0,12"/>
                      <Border Background="#111114" BorderBrush="#1C1C22" BorderThickness="1" CornerRadius="8" Padding="3" HorizontalAlignment="Left">
                        <StackPanel Orientation="Horizontal">
                          <RadioButton x:Name="rbUpdDefault" Style="{StaticResource Seg}" GroupName="upd" Content="Padrão" IsChecked="True"/>
                          <RadioButton x:Name="rbUpdSecurity" Style="{StaticResource Seg}" GroupName="upd" Content="Só segurança"/>
                          <RadioButton x:Name="rbUpdPause" Style="{StaticResource Seg}" GroupName="upd" Content="Pausar 5 semanas"/>
                        </StackPanel>
                      </Border>
                      <TextBlock x:Name="txtUpdDesc" Style="{StaticResource Muted}" Margin="0,10,0,12"/>
                      <Button x:Name="btnUpdApply" Content="Aplicar política" HorizontalAlignment="Left"/>
                    </StackPanel>
                  </Border>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock Text="DNS" Style="{StaticResource H2}"/>
                      <TextBlock x:Name="txtDnsState" Style="{StaticResource Muted}" Margin="0,4,0,12"/>
                      <WrapPanel x:Name="wpDns"/>
                      <TextBlock x:Name="txtDnsDesc" Style="{StaticResource Muted}" Margin="0,4,0,12"/>
                      <Button x:Name="btnDnsApply" Content="Usar este DNS" HorizontalAlignment="Left"/>
                    </StackPanel>
                  </Border>
                </StackPanel>
                <Border Grid.Column="2" Style="{StaticResource Card}" VerticalAlignment="Top" Padding="20,16,20,8">
                  <StackPanel>
                    <TextBlock Text="Recursos do Windows" Style="{StaticResource H2}"/>
                    <TextBlock Style="{StaticResource Muted}" Margin="0,4,0,4" Text="Ligar e desligar pedem reinício. Dá para desfazer na tela Desfazer."/>
                    <StackPanel x:Name="spFeatures"/>
                  </StackPanel>
                </Border>
              </Grid>
              <Border Style="{StaticResource Card}" Padding="20,16,20,8">
                <StackPanel>
                  <TextBlock Text="Correções com um clique" Style="{StaticResource H2}"/>
                  <TextBlock Style="{StaticResource Muted}" Margin="0,4,0,4" Text="Reparos comuns do Windows. Não mudam suas configurações nem seus arquivos."/>
                  <StackPanel x:Name="spFixes"/>
                </StackPanel>
              </Border>
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <TextBlock Text="Painéis clássicos" Style="{StaticResource H2}" Margin="0,0,0,12"/>
                  <WrapPanel x:Name="wpPanels"/>
                </StackPanel>
              </Border>
            </StackPanel>
          </ScrollViewer>

          <!-- RELATÓRIO -->
          <DockPanel x:Name="pageReport" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Relatório" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,6,0,16" Text="Antes x depois de cada execução. Salve uma linha de base e compare depois de reiniciar."/>
              <StackPanel Orientation="Horizontal" Margin="0,0,0,16">
                <Button x:Name="btnCompare" Style="{StaticResource Primary}" Content="Comparar com a linha de base"/>
                <Button x:Name="btnBaseline" Content="Salvar linha de base" Margin="8,0,0,0"/>
                <Button x:Name="btnOpenReports" Content="Abrir pasta" Margin="8,0,0,0"/>
                <Button x:Name="btnPostReboot" Content="Agendar medição pós-reinício" Margin="8,0,0,0"/>
                <Button x:Name="btnShowPost" Content="Ver medição pós-reinício" Margin="8,0,0,0" Visibility="Collapsed"/>
              </StackPanel>
            </StackPanel>
            <Border Style="{StaticResource Card}" Padding="4" Margin="0,0,12,20">
              <TextBox x:Name="txtReport" IsReadOnly="True" BorderThickness="0" Background="Transparent" FontFamily="{StaticResource Mono}" FontSize="12"
                       VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" TextWrapping="NoWrap" Padding="14,12"
                       Text="Ainda não tem relatório. Clique em Simular/Aplicar ou compare com a linha de base."/>
            </Border>
          </DockPanel>

          <!-- DESFAZER -->
          <DockPanel x:Name="pageUndo" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Desfazer" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,6,0,16" Text="Tudo que foi aplicado, com o valor original guardado. Com o modo simulação ligado, só mostra o que voltaria."/>
              <StackPanel Orientation="Horizontal" Margin="0,0,0,16">
                <Button x:Name="btnUndoSel" Style="{StaticResource Primary}" Content="Desfazer marcados"/>
                <Button x:Name="btnUndoAll" Content="Desfazer tudo" Margin="8,0,0,0"/>
                <Button x:Name="btnRestoreUi" Content="Restauração do Sistema" Margin="8,0,0,0"/>
              </StackPanel>
            </StackPanel>
            <ScrollViewer VerticalScrollBarVisibility="Auto">
              <Border Style="{StaticResource Card}" Margin="0,0,12,24" VerticalAlignment="Top"><StackPanel x:Name="spUndo"/></Border>
            </ScrollViewer>
          </DockPanel>

          <!-- LOG -->
          <DockPanel x:Name="pageLog" Visibility="Collapsed">
            <StackPanel DockPanel.Dock="Top">
              <TextBlock Text="Log" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Margin="0,6,0,16" Text="Tudo que foi feito (ou seria feito, no modo simulação)."/>
            </StackPanel>
            <Border Style="{StaticResource Card}" Padding="4" Margin="0,0,12,20">
              <TextBox x:Name="txtLog" IsReadOnly="True" BorderThickness="0" Background="Transparent" FontFamily="{StaticResource Mono}" FontSize="11.5"
                       VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" TextWrapping="NoWrap" Padding="14,12" Foreground="#C4C4CC"/>
            </Border>
          </DockPanel>

          <!-- AJUSTES -->
          <ScrollViewer x:Name="pageSettings" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel Margin="0,0,12,24" MaxWidth="760" HorizontalAlignment="Left">
              <TextBlock Text="Ajustes" Style="{StaticResource H1}"/>
              <TextBlock Style="{StaticResource Sub}" Text="Segurança da execução e onde ficam os arquivos."/>
              <Border Style="{StaticResource Card}">
                <StackPanel>
                  <CheckBox x:Name="chkNoRestore" Style="{StaticResource Switch}">
                    <StackPanel><TextBlock Text="Continuar sem ponto de restauração" Style="{StaticResource H2}" FontSize="13.5"/><TextBlock Style="{StaticResource Muted}" Text="Por padrão, se o Windows não criar o ponto de restauração, nada é aplicado."/></StackPanel>
                  </CheckBox>
                  <Border Height="1" Background="#1C1C22" Margin="0,16"/>
                  <TextBlock Text="Arquivos" Style="{StaticResource H2}" FontSize="13.5"/>
                  <TextBlock x:Name="txtStatePath" Style="{StaticResource Muted}" Margin="0,4,0,12" FontFamily="{StaticResource Mono}"/>
                  <StackPanel Orientation="Horizontal">
                    <Button x:Name="btnOpenState" Content="Abrir pasta de estado"/>
                    <Button x:Name="btnClearIcons" Content="Baixar ícones de novo" Margin="8,0,0,0"/>
                  </StackPanel>
                  <Border Height="1" Background="#1C1C22" Margin="0,16"/>
                  <TextBlock Text="Ícones dos apps" Style="{StaticResource H2}" FontSize="13.5"/>
                  <TextBlock Style="{StaticResource Muted}" Margin="0,4,0,0" Text="Baixados uma vez dos sites oficiais (favicon via Google) e guardados em cache. Quem não tem ícone aparece com a inicial."/>
                </StackPanel>
              </Border>
            </StackPanel>
          </ScrollViewer>
        </Grid>

        <!-- barra de ação -->
        <Border Grid.Row="2" Background="#0B0B0E" BorderBrush="#17171C" BorderThickness="0,1,0,0" Padding="40,14,28,14">
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
            <StackPanel VerticalAlignment="Center">
              <TextBlock x:Name="txtSummary" FontSize="13" Foreground="#E4E4E7" Text="Nada selecionado"/>
              <TextBlock x:Name="txtStatus" FontSize="11.5" Foreground="#6B6B76" Margin="0,2,0,0" Text="Carregando..." TextTrimming="CharacterEllipsis"/>
            </StackPanel>
            <StackPanel Grid.Column="1" Orientation="Horizontal">
              <Button x:Name="btnCancel" Content="Cancelar" Visibility="Collapsed"/>
              <Button x:Name="btnApply" Style="{StaticResource Primary}" Margin="8,0,0,0" Padding="20,10">
                <StackPanel Orientation="Horizontal">
                  <TextBlock x:Name="txtApplyIcon" Text="&#xE768;" FontFamily="{StaticResource Icons}" VerticalAlignment="Center" Margin="0,0,10,0" FontSize="12"/>
                  <TextBlock x:Name="txtApply" Text="Simular"/>
                </StackPanel>
              </Button>
            </StackPanel>
          </Grid>
        </Border>
        <ProgressBar x:Name="pb" Grid.Row="2" Height="2" VerticalAlignment="Top" Maximum="100" Value="0"/>
      </Grid>

      <!-- diálogo -->
      <Grid x:Name="ovl" Grid.ColumnSpan="2" Background="#B8000000" Visibility="Collapsed">
        <Border Width="540" Background="#111114" BorderBrush="#26262E" BorderThickness="1" CornerRadius="16" Padding="26,24" HorizontalAlignment="Center" VerticalAlignment="Center">
          <StackPanel>
            <TextBlock x:Name="ovlTitle" FontFamily="{StaticResource Display}" FontSize="19" FontWeight="SemiBold"/>
            <TextBlock x:Name="ovlBody" Margin="0,12,0,0" TextWrapping="Wrap" Foreground="#A1A1AA" FontSize="13" LineHeight="21"/>
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,24,0,0">
              <Button x:Name="ovlCancel" Content="Cancelar"/>
              <Button x:Name="ovlOk" Style="{StaticResource Primary}" Content="Confirmar" Margin="8,0,0,0"/>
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
    if ($ui.Busy) { Show-FriasDialog 'Espere um pouco' 'Tem uma tarefa rodando. Quando ela terminar você pode continuar.' -InfoOnly; return }
    $ui.Busy = $true
    $ui.OnDone = $OnDone
    $sync = $ui.Sync
    $sync.Done = $false; $sync.Cancel = $false; $sync.Result = $null; $sync.Error = $null
    $sync.ProgressDone = 0; $sync.ProgressTotal = 0; $sync.ProgressText = ''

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
                            Startup     = @(Get-FriasStartupItems)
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
                        if ($base) { Format-FriasCompare $base $now 'Linha de base x agora' }
                        else { Save-FriasBaseline $now; "Ainda não havia linha de base; salvei a de agora ($($now.Taken))." }
                    }
                    'diag'       { @(Get-FriasDiagnostics) }
                    'focus-on'   { Start-FriasFocus -Options $arg; (Get-FriasFocusState) }
                    'focus-off'  { Stop-FriasFocus; (Get-FriasFocusState) }
                    'postreboot' { Register-FriasPostRebootMeasure; (Get-FriasPostRebootPending) }
                    'baseline' { $s = Get-FriasSnapshot; Save-FriasBaseline $s; "Linha de base salva: $($s.Taken)`r`nRAM em uso $($s.RamUsedGB) GB · $($s.StartupEnabled) apps na inicialização." }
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
    param([string]$Title, [string]$Body, [scriptblock]$OnOk, [string]$OkText = 'Confirmar', [switch]$InfoOnly)
    $ui = $global:FriasUi
    $ui.W.ovlTitle.Text = Convert-FriasText $Title
    $ui.W.ovlBody.Text = (($Body -split "`r?`n") | ForEach-Object { Convert-FriasText $_ }) -join "`n"
    $ui.W.ovlOk.Content = $(if ($InfoOnly) { 'Ok' } else { T $OkText })
    $ui.W.ovlCancel.Visibility = $(if ($InfoOnly) { 'Collapsed' } else { 'Visible' })
    $ui.DialogOk = $OnOk
    $ui.W.ovl.Visibility = 'Visible'
}

# ------------------------------------------------------------ elementos --

function ConvertTo-FriasBrush([string]$c) { (New-Object System.Windows.Media.BrushConverter).ConvertFromString($c) }

function New-FriasText([string]$Text, [string]$Color = '#8A8A96', [double]$Size = 12.5, [string]$Weight = 'Normal') {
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
    $d.Height = 1; $d.Background = ConvertTo-FriasBrush '#18181D'
    return $d
}

function New-FriasCardBorder {
    $b = New-Object System.Windows.Controls.Border
    $b.Style = $global:FriasUi.Win.FindResource('Card')
    return $b
}

function Get-FriasAvatarColor([string]$Name) {
    $pal = '#3B82F6', '#8B5CF6', '#EC4899', '#F97316', '#10B981', '#06B6D4', '#EAB308', '#EF4444'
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
        @{ Key = 'essencial'; Glyph = [char]0xE734; Title = 'Essencial'; Desc = 'O básico para qualquer PC: sem propaganda, telemetria e bloatware, mais leve.' }
        @{ Key = 'dev'; Glyph = [char]0xE943; Title = 'Dev'; Desc = 'Essencial + Git, Node, Go, Docker e WSL com teto de RAM.' }
        @{ Key = 'gamer'; Glyph = [char]0xE7FC; Title = 'Gamer'; Desc = 'Essencial + Steam, Epic e Discord, HAGS e prioridade para jogos.' }
        @{ Key = 'criador'; Glyph = [char]0xE714; Title = 'Criação'; Desc = 'Essencial + OBS, Audacity, HandBrake, GIMP e Figma.' }
        @{ Key = ''; Glyph = [char]0xE70F; Title = 'Do zero'; Desc = 'Nada marcado. Você escolhe item por item.' }
    )
    foreach ($d in $defs) {
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $ui.Win.FindResource('PresetCard'); $rb.Tag = $d.Key
        $sp = New-Object System.Windows.Controls.StackPanel
        $ib = New-Object System.Windows.Controls.Border
        $ib.Width = 38; $ib.Height = 38; $ib.CornerRadius = 10; $ib.HorizontalAlignment = 'Left'
        $ib.Background = ConvertTo-FriasBrush '#18181D'
        $g = New-FriasText ([string]$d.Glyph) '#E4E4E7' 16
        $g.FontFamily = $ui.Win.FindResource('Icons'); $g.HorizontalAlignment = 'Center'; $g.VerticalAlignment = 'Center'
        $ib.Child = $g
        [void]$sp.Children.Add($ib)
        $tt = New-FriasText $d.Title '#FAFAFA' 15 'SemiBold'; $tt.Margin = '0,14,0,4'
        [void]$sp.Children.Add($tt)
        [void]$sp.Children.Add((New-FriasText $d.Desc '#8A8A96' 12))
        $rb.Content = $sp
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
                $ui.W.txtStatus.Text = "Perfil carregado. Revise as telas e clique em $($ui.W.txtApply.Text)."
            })
        [void]$ui.W.wpPresets.Children.Add($rb)
        $ui.PresetButtons[$d.Key] = $rb
    }
}

function Build-FriasStats($Snap) {
    $ui = $global:FriasUi
    $ui.W.ugStats.Children.Clear()
    if (-not $Snap) { return }
    $c = $Snap.Disks | Where-Object { $_.Drive -eq $env:SystemDrive } | Select-Object -First 1
    # vírgula na frente: sem ela o PowerShell achata o array de arrays
    $tiles = @(
        , @('RAM em uso', ('{0:N1} GB' -f $Snap.RamUsedGB), ('de {0:N0} GB' -f $Snap.RamTotalGB))
        , @('Na inicialização', "$($Snap.StartupEnabled)", "de $($Snap.StartupTotal) apps")
        , @("Livre no $($env:SystemDrive)", $(if ($c) { '{0:N0} GB' -f $c.FreeGB } else { '-' }), $(if ($c) { 'de {0:N0} GB' -f $c.SizeGB } else { '' }))
        , @('VM do WSL/Docker', ('{0:N1} GB' -f $Snap.WslVmGB), $(if ($Snap.WslVmGB -gt 0) { 'rodando agora' } else { 'parada' }))
    )
    foreach ($t in $tiles) {
        $b = New-Object System.Windows.Controls.Border
        $b.Style = $ui.Win.FindResource('Card'); $b.Margin = '0,0,12,0'; $b.Padding = '18,16'
        $sp = New-Object System.Windows.Controls.StackPanel
        [void]$sp.Children.Add((New-FriasText $t[0] '#8A8A96' 12))
        $v = New-FriasText $t[1] '#FAFAFA' 24 'SemiBold'; $v.FontFamily = $ui.Win.FindResource('Display'); $v.Margin = '0,6,0,0'
        [void]$sp.Children.Add($v)
        [void]$sp.Children.Add((New-FriasText $t[2] '#5C5C68' 11.5))
        $b.Child = $sp
        [void]$ui.W.ugStats.Children.Add($b)
    }
}

function Build-FriasTweaksTab([hashtable]$States) {
    $ui = $global:FriasUi
    $keep = @{}; foreach ($k in @($ui.TweakChecks.Keys)) { $keep[$k] = [bool]$ui.TweakChecks[$k].IsChecked }
    $ui.W.spTweaks.Children.Clear(); $ui.TweakChecks = @{}; $ui.TweakCards = @{}
    $levels = [ordered]@{
        'Seguro'    = @('#22C55E', 'Sem efeito colateral relevante. Bom para qualquer PC.')
        'Avançado'  = @('#F59E0B', 'Mexe em serviços e políticas da máquina. Leia antes de ligar.')
        'Agressivo' = @('#EF4444', 'Desliga recursos que alguém pode usar. Só ligue se sabe que não precisa.')
    }
    foreach ($lv in $levels.Keys) {
        $card = New-FriasCardBorder; $card.Padding = '22,18,22,8'
        $sp = New-Object System.Windows.Controls.StackPanel
        $head = New-Object System.Windows.Controls.StackPanel; $head.Orientation = 'Horizontal'
        $dot = New-Object System.Windows.Shapes.Ellipse; $dot.Width = 8; $dot.Height = 8; $dot.Fill = ConvertTo-FriasBrush $levels[$lv][0]; $dot.Margin = '0,0,10,0'; $dot.VerticalAlignment = 'Center'
        [void]$head.Children.Add($dot)
        [void]$head.Children.Add((New-FriasText $lv '#FAFAFA' 15 'SemiBold'))
        [void]$sp.Children.Add($head)
        $hd = New-FriasText $levels[$lv][1] '#8A8A96' 12.5; $hd.Margin = '18,2,0,12'
        [void]$sp.Children.Add($hd)
        foreach ($t in (Get-FriasTweaks | Where-Object { $_.Level -eq $lv -and -not $_.Hidden })) {
            [void]$sp.Children.Add((New-FriasDivider))
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Style = $ui.Win.FindResource('Switch'); $cb.Tag = $t.Id; $cb.Margin = '0,14'
            $content = New-Object System.Windows.Controls.StackPanel
            $title = New-Object System.Windows.Controls.WrapPanel
            [void]$title.Children.Add((New-FriasText $t.Name '#F4F4F5' 13.5 'SemiBold'))
            if ($States -and $States[$t.Id]) { [void]$title.Children.Add((New-FriasChip 'já aplicado' '#22C55E')) }
            if ($t.Admin) { [void]$title.Children.Add((New-FriasChip 'admin' '#A1A1AA')) }
            $impColor = @{ 'alto' = '#22C55E'; 'médio' = '#60A5FA'; 'baixo' = '#A1A1AA'; 'conforto' = '#C084FC' }[$t.Impact]
            [void]$title.Children.Insert(1, (New-FriasChip $(if ($t.Impact -eq 'conforto') { 'conforto' } else { "impacto $($t.Impact)" }) $impColor))
            if ($t.Restart) { [void]$title.Children.Add((New-FriasChip $t.Restart.ToLower() '#71717A')) }
            [void]$content.Children.Add($title)
            $d = New-FriasText $t.Desc '#8A8A96' 12.5; $d.Margin = '0,4,0,0'
            [void]$content.Children.Add($d)
            if ($t.ImpactNote) { $n = New-FriasText $t.ImpactNote '#5C5C68' 11.5; $n.Margin = '0,3,0,0'; $n.FontStyle = 'Italic'; [void]$content.Children.Add($n) }
            $cb.Content = $content
            if ($keep.ContainsKey($t.Id)) { $cb.IsChecked = $keep[$t.Id] }
            [void]$sp.Children.Add($cb)
            $ui.TweakChecks[$t.Id] = $cb
        }
        $card.Child = $sp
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
    $t = New-FriasText $Text '#E4E4E7' 12.5; $t.TextWrapping = 'NoWrap'; $t.TextTrimming = 'CharacterEllipsis'; $t.MaxWidth = 200
    [void]$sp.Children.Add($t)
    if ($Note) { $n = New-FriasText $Note '#5C5C68' 11; $n.Margin = '6,0,0,0'; $n.VerticalAlignment = 'Center'; [void]$sp.Children.Add($n) }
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
        if (-not $installed) { $cb.Opacity = 0.55 }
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
        [void]$title.Children.Add((New-FriasText $it.Name '#F4F4F5' 13.5 'SemiBold'))
        [void]$title.Children.Add((New-FriasChip $it.Scope.ToLower() '#A1A1AA'))
        if ($protected) { [void]$title.Children.Add((New-FriasChip 'protegido' '#22C55E')) }
        if (-not $it.Enabled) { [void]$title.Children.Add((New-FriasChip 'já desligado' '#71717A')) }
        [void]$content.Children.Add($title)
        $d = New-FriasText $it.Command '#5C5C68' 11.5; $d.TextWrapping = 'NoWrap'; $d.TextTrimming = 'CharacterEllipsis'; $d.Margin = '0,4,0,0'; $d.ToolTip = $it.Command
        [void]$content.Children.Add($d)
        $cb.Content = $content
        $cb.Add_Unchecked({ param($s) $global:FriasUi.W.txtStatus.Text = "$($s.Tag) vai deixar de abrir com o Windows ao aplicar." })
        if ($keep.ContainsKey($key) -and $cb.IsEnabled) { $cb.IsChecked = $keep[$key] }
        [void]$ui.W.spStartup.Children.Add($cb)
        $ui.StartupChecks[$key] = $cb
    }
}

function Build-FriasCleanupTab {
    $ui = $global:FriasUi
    $ui.W.spCleanup.Children.Clear(); $ui.CleanupChecks = @{}; $ui.CleanupSizes = @{}
    $first = $true
    foreach ($c in Get-FriasCleanupCatalog) {
        if (-not $first) { [void]$ui.W.spCleanup.Children.Add((New-FriasDivider)) }; $first = $false
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Switch'); $cb.Tag = $c.Id; $cb.Margin = '0,10'
        $row = New-Object System.Windows.Controls.WrapPanel
        [void]$row.Children.Add((New-FriasText $c.Name '#E4E4E7' 13))
        if ($c.Admin) { [void]$row.Children.Add((New-FriasChip 'admin' '#A1A1AA')) }
        $size = New-FriasText '' '#60A5FA' 12 'SemiBold'; $size.Margin = '10,0,0,0'; $size.VerticalAlignment = 'Center'
        [void]$row.Children.Add($size)
        $cb.Content = $row
        [void]$ui.W.spCleanup.Children.Add($cb)
        $ui.CleanupChecks[$c.Id] = $cb
        $ui.CleanupSizes[$c.Id] = $size
    }
}

function Build-FriasUndoTab($Journals) {
    $ui = $global:FriasUi
    $ui.W.spUndo.Children.Clear(); $ui.UndoChecks = @{}
    if (-not $Journals) {
        $e = New-FriasText 'Nada aplicado ainda (ou tudo já foi desfeito).' '#8A8A96' 13
        [void]$ui.W.spUndo.Children.Add($e); return
    }
    $first = $true
    foreach ($j in $Journals) {
        if (-not $first) { [void]$ui.W.spUndo.Children.Add((New-FriasDivider)) }; $first = $false
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $ui.Win.FindResource('Check'); $cb.Tag = $j.Id; $cb.Margin = '0,10'
        $sp = New-Object System.Windows.Controls.StackPanel
        [void]$sp.Children.Add((New-FriasText $j.Title '#F4F4F5' 13 'SemiBold'))
        [void]$sp.Children.Add((New-FriasText ("{0} alteração(ões) · aplicado em {1}" -f $j.Count, ($j.Applied -replace 'T', ' ')) '#6B6B76' 11.5))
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
    $t = & $cnt $ui.TweakChecks; if ($t) { $parts += & $pl $t '{0} tweak' '{0} tweaks' }
    $b = & $cnt $ui.BloatChecks; if ($b) { $parts += & $pl $b '{0} remoção' '{0} remoções' }
    $s = @($ui.StartupChecks.Values | Where-Object { $_.IsEnabled -and -not $_.IsChecked }).Count; if ($s) { $parts += & $pl $s '{0} fora da inicialização' '{0} fora da inicialização' }
    $c = & $cnt $ui.CleanupChecks; if ($c) { $parts += & $pl $c '{0} limpeza' '{0} limpezas' }
    if ($ui.W.chkWsl.IsChecked) { $parts += '.wslconfig' }
    $e = $ui.W.lbExcl.Items.Count; if ($e) { $parts += & $pl $e '{0} exclusão do Defender' '{0} exclusões do Defender' }
    $ui.W.txtSummary.Text = $(if ($parts) { $parts -join '  ·  ' } else { T 'Nada selecionado' })
    $dry = [bool]$ui.W.chkDryRun.IsChecked
    $ui.W.txtApply.Text = $(if ($dry) { T 'Simular' } else { T 'Aplicar' })
    $ui.W.txtApplyIcon.Text = $(if ($dry) { [string][char]0xE768 } else { [string][char]0xE73E })
    $ui.W.txtDryHint.Text = $(if ($dry) { T 'nada é alterado' } else { T 'vai aplicar de verdade' })
    $ui.W.txtDryHint.Foreground = ConvertTo-FriasBrush $(if ($dry) { '#6B6B76' } else { '#F59E0B' })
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
    $W = @{}
    $xml.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object {
        $n = $_.Attributes | Where-Object LocalName -eq 'Name' | Select-Object -First 1
        $W[$n.Value] = $win.FindName($n.Value)
    }
    $sync = [hashtable]::Synchronized(@{ Log = New-Object System.Collections.Concurrent.ConcurrentQueue[string]; Done = $false; Cancel = $false })
    $global:FriasUi = @{
        Win = $win; W = $W; Sync = $sync; Busy = $false; Loading = $false
        AppChecks = @{}; AppTiles = @{}; TweakChecks = @{}; TweakCards = @{}; BloatChecks = @{}; StartupChecks = @{}; CleanupChecks = @{}; CleanupSizes = @{}; UndoChecks = @{}
        IconDone = [hashtable]::Synchronized(@{}); IconApplied = @{}
        WslDefault = $null; Scan = $null; InitialProfile = $InitialProfile; ProfileName = $null; DialogOk = $null
        SideJobs = @{}; SideOut = [hashtable]::Synchronized(@{}); Relaunch = $null; AppCat = ''
    }
    $ui = $global:FriasUi
    $global:FriasCtx.Sync = $sync
    Initialize-FriasState

    $W.txtSub.Text = "v$($global:FriasCtx.Version) · $(if ($global:FriasCtx.IsAdmin) { 'admin' } else { T 'sem admin: só simulação' })"
    $W.txtStatePath.Text = $global:FriasCtx.StateDir
    $W.txtNeverRemove.Text = (Get-FriasNeverRemoveDefault) -join "`r`n"

    Build-FriasPresets
    Build-FriasAppsTab
    Build-FriasTweaksTab @{}
    Build-FriasCleanupTab
    Build-FriasFocusOpts
    Build-FriasSystemPage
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
                    Show-FriasDialog 'Espere um pouco' 'Tem uma tarefa rodando. Quando ela terminar você pode trocar o idioma.' -InfoOnly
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
                $ui.W.txtCrumb.Text = "Frias.dev PC Setup  /  $($s.Content)"
            })
    }
    $W.txtCrumb.Text = "Frias.dev PC Setup  /  $($W.navHome.Content)"
    $global:FriasGoTo = { param($nav) $global:FriasUi.W[$nav].IsChecked = $true }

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
            if ($ui.Tick % 4 -eq 0) { Update-FriasSummary; Receive-FriasSideJobs }
            if ($global:FriasCtx.Lang -eq 'en' -and $ui.W.txtStatus.Text -ne $ui.LastStatus) {
                $ui.LastStatus = Convert-FriasText $ui.W.txtStatus.Text; $ui.W.txtStatus.Text = $ui.LastStatus
            }
        })
    $timer.Start()

    # --- scan
    $global:FriasDoScan = {
        $global:FriasUi.W.txtStatus.Text = T 'Lendo o estado do sistema (apps, tweaks, inicialização)...'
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
            Build-FriasUndoTab $r.Journals
            Build-FriasStats $r.Snapshot
            Update-FriasFocusUi $r.Focus
            $ui.W.btnShowPost.Visibility = $(if ($r.PostReport) { 'Visible' } else { 'Collapsed' })
            $ui.W.btnPostReboot.Content = $(if ($r.PostPending) { T 'Medição agendada ✓' } else { T 'Agendar medição pós-reinício' })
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
            $ui.W.txtStatus.Text = T 'Pronto. Escolha um perfil ou marque o que quiser.'
            if ($first) { Start-FriasUpgradeCheck; Start-FriasSystemScan }
            if (-not $ui.Diag) { & $global:FriasDoDiag }
        }
    }
    $global:FriasDoDiag = {
        $global:FriasUi.W.txtStatus.Text = T 'Rodando o diagnóstico...'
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
                & $global:FriasGoTo 'navLog'
                New-FriasWorker -Job 'plan' -Arg @{ Plan = (Get-FriasUiProfile); NoRestore = [bool]$ui.W.chkNoRestore.IsChecked } -OnDone {
                    param($r)
                    if ($r) { $global:FriasUi.W.txtReport.Text = $r; & $global:FriasGoTo 'navReport' }
                    & $global:FriasDoScan
                }
            }
            if ($ui.W.chkDryRun.IsChecked) { & $run; return }
            Show-FriasDialog 'Aplicar de verdade?' ("$(Get-FriasPlanSummary $p)`n`nAntes de mudar qualquer coisa: ponto de restauração e backup do registro.") -OkText 'Aplicar' -OnOk $run
        })
    $W.btnCancel.Add_Click({ $global:FriasUi.Sync.Cancel = $true; $global:FriasUi.W.txtStatus.Text = 'Cancelando depois do passo atual...' })

    $W.chkFossOnly.Add_Click({ Update-FriasAppFilter })
    $W.chkInstalledOnly.Add_Click({ Update-FriasAppFilter })
    $global:FriasSelApps = { @($global:FriasUi.AppChecks.Keys | Where-Object { $global:FriasUi.AppChecks[$_].IsChecked }) }
    $W.btnAppsSelectUpdates.Add_Click({ foreach ($id in $global:FriasUi.AppTiles.Keys) { if ($global:FriasUi.AppTiles[$id].Update) { $global:FriasUi.AppChecks[$id].IsChecked = $true } } })
    $W.btnAppsUpdate.Add_Click({
            $ids = & $global:FriasSelApps
            if (-not $ids) { Show-FriasDialog 'Nenhum app marcado' 'Marque os apps que quer atualizar (ou clique em "com atualização: marcar").' -InfoOnly; return }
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
            Show-FriasDialog 'Desinstalar?' ((T 'Vai desinstalar: {0}. Isso não tem desfazer.') -f $names) -OkText 'Desinstalar' -OnOk $go
        })
    $W.rbUpdDefault.Add_Checked({ Update-FriasUpdateDesc })
    $W.rbUpdSecurity.Add_Checked({ Update-FriasUpdateDesc })
    $W.rbUpdPause.Add_Checked({ Update-FriasUpdateDesc })
    $W.btnUpdApply.Add_Click({
            $ui = $global:FriasUi
            $global:FriasTmpMode = if ($ui.W.rbUpdSecurity.IsChecked) { 'security' } elseif ($ui.W.rbUpdPause.IsChecked) { 'pause' } else { 'default' }
            $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'updates' -Arg $global:FriasTmpMode -OnDone { Start-FriasSystemScan } }
            if ($ui.W.chkDryRun.IsChecked) { & $go; return }
            Show-FriasDialog 'Mudar a política de atualizações?' $ui.W.txtUpdDesc.Text -OkText 'Aplicar' -OnOk $go
        })
    $W.btnDnsApply.Add_Click({
            $ui = $global:FriasUi
            $global:FriasTmpDnsSel = @($ui.DnsButtons.Keys | Where-Object { $ui.DnsButtons[$_].IsChecked })[0]
            $go = { & $global:FriasGoTo 'navLog'; New-FriasWorker -Job 'dns' -Arg $global:FriasTmpDnsSel -OnDone { Start-FriasSystemScan } }
            if ($ui.W.chkDryRun.IsChecked) { & $go; return }
            Show-FriasDialog 'Trocar o DNS?' ((T 'Todos os adaptadores conectados vão usar: {0}. Dá para voltar na tela Desfazer.') -f $ui.DnsButtons[$global:FriasTmpDnsSel].Content) -OkText 'Trocar' -OnOk $go
        })
    $W.txtAppSearch.Add_TextChanged({ Update-FriasAppFilter })
    $mgr = { $ui = $global:FriasUi; if ($ui.W.rbMgrWinget.IsChecked) { 'winget' } elseif ($ui.W.rbMgrChoco.IsChecked) { 'choco' } else { 'auto' } }
    $global:FriasGetMgr = $mgr
    $W.btnAppsNone.Add_Click({ foreach ($cb in $global:FriasUi.AppChecks.Values) { $cb.IsChecked = $false } })
    $W.btnAppsInstall.Add_Click({
            $ids = @($global:FriasUi.AppChecks.Keys | Where-Object { $global:FriasUi.AppChecks[$_].IsChecked })
            if (-not $ids) { Show-FriasDialog 'Nenhum app marcado' 'Clique nos apps que quer instalar e tente de novo.' -InfoOnly; return }
            & $global:FriasGoTo 'navLog'
            New-FriasWorker -Job 'install' -Arg @{ Ids = $ids; Manager = (& $global:FriasGetMgr) } -OnDone { & $global:FriasDoScan }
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
                    if ($t) { $t.Text = $(if ($m.SizeGB -ge 0.01) { '~{0:N2} GB' -f $m.SizeGB } else { 'medido ao rodar' }) }
                }
            }
        })
    $W.btnDockerSettings.Add_Click({
            $exe = Join-Path $env:ProgramFiles 'Docker\Docker\Docker Desktop.exe'
            if (Test-Path $exe) { Start-Process $exe } else { Show-FriasDialog 'Docker Desktop não encontrado' 'Instale pelo catálogo de apps (Docker Desktop).' -InfoOnly }
        })

    $W.btnDiagRun.Add_Click({ & $global:FriasDoDiag })
    $W.btnHomeDiag.Add_Click({ & $global:FriasGoTo 'navDiag' })
    $W.btnPostReboot.Add_Click({
            New-FriasWorker -Job 'postreboot' -OnDone {
                param($r)
                $ui = $global:FriasUi
                if ($r) { $ui.W.btnPostReboot.Content = 'Medição agendada ✓'; $ui.W.txtStatus.Text = 'Agendado: 3 minutos depois do próximo login a ferramenta mede o PC sozinha.' }
                else { $ui.W.txtStatus.Text = $(if ($ui.W.chkDryRun.IsChecked) { 'Simulação: nada foi agendado. Desligue o modo simulação para agendar.' } else { 'Não deu para agendar: veja o Log.' }) }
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
                if ($ui.W.chkDryRun.IsChecked) { $ui.W.txtStatus.Text = 'Simulação do Modo Foco: veja no Log o que seria fechado. Desligue o modo simulação para valer.' }
            }
        })
    $W.btnCompare.Add_Click({ New-FriasWorker -Job 'compare' -OnDone { param($r) $global:FriasUi.W.txtReport.Text = "$r" } })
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
        Show-FriasDialog 'Desfazer?' "Volta $($ids.Count) item(s) para o valor original." -OkText 'Desfazer' -OnOk $go
    }
    $W.btnUndoSel.Add_Click({ & $global:FriasUndo @($global:FriasUi.UndoChecks.Keys | Where-Object { $global:FriasUi.UndoChecks[$_].IsChecked }) })
    $W.btnUndoAll.Add_Click({ & $global:FriasUndo @($global:FriasUi.UndoChecks.Keys) })

    $win.Add_Closing({
            param($s, $e)
            $ui = $global:FriasUi
            if ($ui.Busy -and -not $ui.ForceClose) {
                $e.Cancel = $true
                Show-FriasDialog 'Tem uma tarefa rodando' 'Fechar agora cancela depois do passo atual. Quer fechar mesmo assim?' -OkText 'Fechar' -OnOk {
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
